import Foundation

/// The decision of who counts as a returning pre-2.0 user. Pure, so
/// tools/takes/evaluate.sh can test it without touching real preferences.
enum LicenseRules {
    /// Preferences that only real use of a 1.x build wrote.
    static let v1Keys = [
        "enabledModifiers", "incrementalMode", "clipboardCyclingEnabled",
        "floatingMicSize", "dictationLocale",
    ]

    /// `persisted` must be what is saved on disk for the app, not values that
    /// merely have a registered default.
    ///
    /// The check is only meaningful the first time 2.0 runs. 2.0 writes these
    /// same preferences during ordinary use, so asking again on a later launch
    /// would hand every trial user a free licence the moment they changed a
    /// setting. `alreadyChecked`, a stored trial start and a stored token each
    /// prove that 2.0 has run here before.
    static func isReturningV1User(persisted: [String: Any], alreadyChecked: Bool,
                                  hasTrialStart: Bool, hasToken: Bool) -> Bool {
        guard !alreadyChecked, !hasTrialStart, !hasToken else { return false }
        return v1Keys.contains { persisted[$0] != nil }
    }
}
