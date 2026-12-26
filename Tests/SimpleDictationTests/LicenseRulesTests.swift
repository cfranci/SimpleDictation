import Testing
import Foundation

struct LicenseRulesTests {
    @Test("REQ-001#939e first 2.0 launch with a persisted 1.x preference is a returning v1 user")
    func returningUserOnFirstRun() {
        for key in LicenseRules.v1Keys {
            let r = LicenseRules.isReturningV1User(
                persisted: [key: true], alreadyChecked: false, hasTrialStart: false, hasToken: false)
            #expect(r == true, "\(key) alone should count")
        }
    }

    @Test("REQ-002#e0a4 a prior check, trial start or token blocks the grandfather free pass")
    func laterLaunchesNeverGrandfather() {
        let v1: [String: Any] = ["enabledModifiers": 1, "dictationLocale": "en-US"]
        #expect(LicenseRules.isReturningV1User(persisted: v1, alreadyChecked: true, hasTrialStart: false, hasToken: false) == false)
        #expect(LicenseRules.isReturningV1User(persisted: v1, alreadyChecked: false, hasTrialStart: true, hasToken: false) == false)
        #expect(LicenseRules.isReturningV1User(persisted: v1, alreadyChecked: false, hasTrialStart: false, hasToken: true) == false)
    }

    @Test("REQ-003#5816 no persisted 1.x preference means not a returning user")
    func freshInstallIsNotGrandfathered() {
        #expect(LicenseRules.isReturningV1User(persisted: [:], alreadyChecked: false, hasTrialStart: false, hasToken: false) == false)
        // A key that 2.0 itself registers a default for is not a v1-only key.
        #expect(LicenseRules.isReturningV1User(persisted: ["someNewTwoDotOhKey": 1], alreadyChecked: false, hasTrialStart: false, hasToken: false) == false)
    }
}
