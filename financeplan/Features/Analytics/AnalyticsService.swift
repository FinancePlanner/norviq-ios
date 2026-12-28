import Foundation
import PostHog

@MainActor
final class AnalyticsService {
    nonisolated deinit {}

    func track(_ event: String, properties: [String: Any] = [:]) {
        PostHogSDK.shared.capture(event, properties: properties.isEmpty ? nil : properties)
    }
}
