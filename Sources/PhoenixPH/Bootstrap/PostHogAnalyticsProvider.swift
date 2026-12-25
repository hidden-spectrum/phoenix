//
//  Copyright © 2025 Hidden Spectrum, LLC. All rights reserved.
//

@_exported import Phoenix
@_exported import PostHog

import OSLog
import MetricKit
import StoreKit
import Synchronization


public final class PostHogAnalyticsProvider: AnalyticsProvider {
    
    // MARK: Private
    
    private let config: PostHogConfig
    private let postHog = PostHogSDK.shared

    // PostHog applies registered properties to events but doesn't expose them to captureLog.
    private let globalLogProperties = Mutex<AnalyticsParameters>([:])
    
    private let log = Logger(subsystem: "io.hspec.phoenix", category: "PostHogAnalyticsProvider")
    private var userId: String? = nil
    
    // MARK: Lifecycle
    
    public init(with config: PostHogConfig) {
        self.config = config
        postHog.setup(config)
    }
    
    // MARK: Provider Lifecycle
    
    public func setup() {
        postHog.reloadFeatureFlags()
    }
    
    public func flush() {
        postHog.flush()
    }
    
    // MARK: User Properties
    
    public func setUserId(_ userId: String?) {
        setUserId(userId, userProperties: [:])
    }

    public func setUserId(_ userId: String?, userProperties: AnalyticsParameters) {
        guard let userId else {
            return
        }
        let postHogProperties = userProperties.mappedToPostHogParameters()
        if postHogProperties.isEmpty {
            postHog.identify(userId)
        } else {
            postHog.identify(userId, userProperties: postHogProperties)
        }
        self.userId = postHog.getDistinctId()
    }
    
    public func setUserProperty(_ property: AnalyticsParameter, to value: AnalyticsParameterValue?) {
        guard let value else {
            postHog.unregister(property.rawValue)
            return
        }
        setUserProperties([property: value])
    }
    
    public func setUserProperties(_ properties: AnalyticsParameters) {
        guard let userId else {
            log.warning("PostHog userId not set, user properties will be replayed on setUserId")
            return
        }
        let postHogProperties = properties.mappedToPostHogParameters()
        postHog.identify(userId, userProperties: postHogProperties)
    }
    
    // MARK: Global Properties
    
    public func registerGlobalProperties(_ properties: AnalyticsParameters) {
        let mappedProperties = properties.mappedToPostHogParameters()
        globalLogProperties.withLock { registered in
            postHog.register(mappedProperties)
            for (key, value) in properties where mappedProperties[key.rawValue] != nil {
                registered[key] = value
            }
        }
    }
    
    public func unregisterGlobalProperty(_ property: AnalyticsParameter) {
        globalLogProperties.withLock { registered in
            postHog.unregister(property.rawValue)
            registered[property] = nil
        }
    }
    
    // MARK: Events
    
    public func logScreenView(_ screen: AnalyticsScreen, class screenClass: String? = nil, parameters: AnalyticsParameters?) {
        postHog.screen(screen.rawValue, properties: parameters?.mappedToPostHogParameters() ?? [:])
    }
    
    public func logEvent(_ event: AnalyticsEvent, on screen: AnalyticsScreen?, additionalParameters: AnalyticsParameters) {
        let finalParameters = event.parameters
            .combining(with: additionalParameters)
            .combining(with: [.screenName: screen?.rawValue])
            .mappedToPostHogParameters()
        postHog.capture(event.rawValue, properties: finalParameters)
    }
    
    // MARK: Error & Crash Logging
    
    public func log(_ level: AnalyticsLogLevel, message: String, on screen: AnalyticsScreen?, additionalParameters: AnalyticsParameters) {
        let globalProperties = globalLogProperties.withLock { $0 }
        let attributes = globalProperties
            .combining(with: additionalParameters)
            .combining(with: [.logScreenName: screen?.rawValue])
            .mappedToPostHogParameters()
        postHog.captureLog(message, level: level.postHogLevel, attributes: attributes)
    }
    
    // MARK: Feature Flags & A/B Testing
    
    public func reloadFeatureFlags() async {
        await withCheckedContinuation { continuation in
            postHog.reloadFeatureFlags { _ in
                continuation.resume()
            }
        }
    }
    
    public func featureEnabled<Value>(_ feature: AnalyticsFeatureFlag<Value>) -> Bool {
        postHog.isFeatureEnabled(feature.rawValue)
    }

    public func featureFlagValue<Value>(_ feature: AnalyticsFeatureFlag<Value>) -> Value? {
        postHog.getFeatureFlagResult(feature.rawValue)?.payload as? Value
    }

    public func featureFlagValue<Value: Decodable>(_ feature: AnalyticsFeatureFlag<Value>) -> Value? {
        feature.decodePayload(postHog.getFeatureFlagResult(feature.rawValue)?.payload)
    }
    
    public func enabledVariant<Variant: AnalyticsExperimentVariant>(for experiment: AnalyticsExperiment<Variant>) -> Variant? {
        guard let rawVariant = postHog.getFeatureFlag(experiment.rawValue) as? String else {
            return nil
        }
        guard let variant = Variant(rawValue: rawVariant) else {
            assertionFailure("Unknown variant '\(rawVariant)' for experiment '\(experiment.rawValue)'")
            return nil
        }
        return variant
    }
}
