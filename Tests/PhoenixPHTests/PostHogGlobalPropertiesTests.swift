//
//  Copyright © 2026 Hidden Spectrum, LLC. All rights reserved.
//

import PhoenixPH

import Foundation
import Synchronization
import Testing


@Suite("PostHog Global Properties")
struct PostHogGlobalPropertiesTests {

    @Test("Logs inherit current global properties and per-call overrides stay local")
    func globalProperties() {
        let token = "phoenix-tests-\(UUID().uuidString)"
        let config = PostHogConfig(projectToken: token, host: "http://127.0.0.1:1")
        config.preloadFeatureFlags = false
        config.captureApplicationLifecycleEvents = false
        config.captureScreenViews = false
        config.enableSwizzling = false

        let logs = Mutex<[String: [String: String]]>([:])
        let events = Mutex<[String: [String: String]]>([:])
        config.logs.setBeforeSend { record in
            let message = record.body
            let attributes = record.attributes.compactMapValues { $0 as? String }
            logs.withLock { $0[message] = attributes }
            return nil
        }
        config.setBeforeSend { event in
            let name = event.event
            let properties = event.properties.compactMapValues { $0 as? String }
            events.withLock { $0[name] = properties }
            return nil
        }

        let provider = PostHogAnalyticsProvider(with: config)
        defer { PostHogSDK.shared.close() }
        let phoenix = Phoenix(provider: provider)
        let screen = AnalyticsScreen("checkout")

        phoenix.registerGlobalProperties([.contentType: "book", .currency: "USD"])
        phoenix.log(.info, "initial")
        phoenix.registerGlobalProperties([.currency: "EUR"])
        phoenix.log(.info, "override", on: screen, additionalParameters: [.currency: "GBP"])
        phoenix.log(.info, "updated")
        let event = AnalyticsEvent("purchase", parameters: [.currency: "CAD"])
        phoenix.logEvent(event, on: screen)
        phoenix.unregisterGlobalProperty(.contentType)
        phoenix.log(.info, "removed")
        let nextEvent = AnalyticsEvent("refund")
        phoenix.logEvent(nextEvent)

        let attributes = logs.withLock { $0 }
        #expect(attributes["initial"] == ["content_type": "book", "currency": "USD"])
        #expect(attributes["override"] == ["content_type": "book", "currency": "GBP", "screen.name": "checkout"])
        #expect(attributes["updated"] == ["content_type": "book", "currency": "EUR"])
        #expect(attributes["removed"] == ["currency": "EUR"])

        let properties = events.withLock { $0 }
        #expect(properties["purchase"]?["content_type"] == "book")
        #expect(properties["purchase"]?["currency"] == "CAD")
        #expect(properties["purchase"]?["$screen_name"] == "checkout")
        #expect(properties["refund"]?["content_type"] == nil)
        #expect(properties["refund"]?["currency"] == "EUR")
    }
}
