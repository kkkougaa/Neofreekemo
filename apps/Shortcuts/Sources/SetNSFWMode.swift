//
//  SetNSFWMode.swift
//  NFBShortcuts
//

import AppIntents
import Foundation

@available(iOS 17.0, *)
struct NFBShortcutsPackage: AppIntentsPackage {}

// Runs inside the app's process (launched in the background when it is not running),
// so it writes the same setting as the drawer row (src/Hooks/SensitiveToggle.x).
@available(iOS 16.0, *)
struct SetNSFWModeIntent: AppIntent {
    static let title: LocalizedStringResource = "NSFW 모드 설정"
    static let description = IntentDescription("NSFW 모드를 켜거나 꺼요. 앱은 열리지 않아요.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "NSFW 모드", default: false)
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("NSFW 모드 \(\.$enabled)")
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(enabled, forKey: "disable_sensitive_tweet_warnings")
        return .result()
    }
}
