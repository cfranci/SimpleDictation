// Sources/LicenseManager.swift
// SimpleDictation license layer.
//
// Polar.sh is the paid path: unauthenticated Customer Portal license-key
// activate / validate / deactivate. No access token is embedded in the app.
// This build defaults to Polar SANDBOX until CF reviews and approves live cutover.
//
// Transition fallbacks (existing users must not be broken):
//   - grandfathered pre-2.0 users stay licensed forever
//   - already-stored SD1- Ed25519 tokens still verify offline
//   - SD42-XXXX-XXXX-XXXX codes still redeem once against the Cloudflare Worker
//
// Fail-open on a build fault; degrade, never brick.

import Foundation
import CryptoKit
import Combine
import IOKit

enum LicenseState: Equatable {
    case licensed(email: String)   // paid, Reddit key, Polar key, or grandfathered pre-2.0 user
    case trial(daysLeft: Int)      // generous 14-day window for a fresh v2 install
    case expired                   // trial elapsed -> Apple Speech only, never bricked
}

enum LicenseError: LocalizedError {
    case network
    case serverRejected(String)
    case badToken
    case alreadyActivated
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .network:
            return "Could not reach the license server. Check your connection and try again. The app keeps working in the meantime."
        case .serverRejected(let m):
            return m.isEmpty ? "That code was not accepted. Check for typos (Polar keys look like SD-<UUID>)." : m
        case .badToken:
            return "Activation could not be verified. Please try again, or email chaseefrancis1@gmail.com."
        case .alreadyActivated:
            return "That key is already active on its two Macs. Deactivate one from Settings, License, or email chaseefrancis1@gmail.com."
        case .notConfigured:
            return "Licensing is not configured yet. Email chaseefrancis1@gmail.com."
        }
    }
}

/// Polar environment. This PR ships `.sandbox`. Flip to `.production` only after CF approves live cutover.
enum PolarEnvironment: String {
    case sandbox
    case production
}

final class LicenseManager: ObservableObject {
    static let shared = LicenseManager()

    // MARK: Polar config
    //
    // Safe to commit: organization_id, checkout URL, org slug, and benefit_id
    // are public identifiers. NEVER put a Polar access token in this app.
    //
    // SANDBOX values are wired below. Production cutover is a later, reviewed change:
    // flip polarEnvironment to .production and replace these four constants with the
    // production organization id, checkout URL, slug, and benefit id.

    /// Default is sandbox for this PR. Production cutover is a later, reviewed change.
    static let polarEnvironment: PolarEnvironment = .sandbox

    /// Sandbox organization UUID (Settings → Identifiers on sandbox.polar.sh).
    static let polarOrganizationID = "99d37b13-01b8-4b24-95a9-6d5d88f1dd5a"

    /// Sandbox Checkout Link redirect for the $4.20 SimpleDictation product.
    static let polarCheckoutURLString = "https://sandbox-api.polar.sh/v1/checkout-links/polar_cl_RPiMrBmheBekwI0sqR0bf7sTVHyjk95yAkF1r0E7m8d/redirect"

    /// Sandbox organization slug. Customer Portal: https://sandbox.polar.sh/simpledictation/portal
    static let polarOrganizationSlug = "simpledictation"

    /// Sandbox License Keys benefit id. Scopes validation to SimpleDictation.
    static let polarBenefitID = "1799465c-2521-445c-8ea3-f14ef9e6d8b2"

    /// Polar API version pinned for this client. Sandbox requests send Polar-Version: 2026-10.
    static let polarAPIVersion = "2026-10"

    static var polarAPIBaseURL: String {
        switch polarEnvironment {
        case .sandbox:    return "https://sandbox-api.polar.sh"
        case .production: return "https://api.polar.sh"
        }
    }

    static var polarCustomerPortalURLString: String {
        switch polarEnvironment {
        case .sandbox:
            return "https://sandbox.polar.sh/\(polarOrganizationSlug)/portal"
        case .production:
            return "https://polar.sh/\(polarOrganizationSlug)/portal"
        }
    }

    static var buyURL: URL {
        URL(string: polarCheckoutURLString) ?? URL(string: "https://cfranci.github.io/SimpleDictation/buy.html")!
    }

    static var customerPortalURL: URL {
        URL(string: polarCustomerPortalURLString)
            ?? URL(string: polarEnvironment == .sandbox ? "https://sandbox.polar.sh" : "https://polar.sh")!
    }

    static var polarCheckoutLooksConfigured: Bool {
        !polarCheckoutURLString.contains("REPLACE_WITH_")
    }

    static var polarOrganizationLooksConfigured: Bool {
        let id = polarOrganizationID.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && !id.contains("REPLACE_WITH_")
    }

    // MARK: Legacy Worker (temporary SD42 fallback)

    // Safe to commit: PUBLIC verify key only. The PRIVATE key lives ONLY as a Cloudflare Worker secret.
    private static let publicKeyB64 = "g0917Ql8Kfp6mEGt5k23rlbTdLrmyyQ4iiOdOJK3of0="
    static let workerBaseURL = "https://simpledictation-licenses.api-king.workers.dev"
    static let supportEmail = "chaseefrancis1@gmail.com"

    /// How long a previously valid Polar check keeps the app unlocked while offline.
    static let offlineGraceDays = 14

    private let trialDays = 14

    // MARK: UserDefaults keys (domain com.simpledictation.app, no migration chain)
    private let tokenKey            = "SimpleDictation.licenseToken"          // legacy SD1- token
    private let emailKey            = "SimpleDictation.licenseEmail"
    private let firstRunKey         = "SimpleDictation.trialFirstRun"
    private let maxDaysKey          = "SimpleDictation.trialMaxDays"
    private let grandfatherKey      = "SimpleDictation.grandfathered"
    private let grandfatherCheckedKey = "SimpleDictation.grandfatherChecked"
    private let deviceIDKey         = "SimpleDictation.deviceID"
    private let polarKeyKey         = "SimpleDictation.polarLicenseKey"
    private let polarActivationKey  = "SimpleDictation.polarActivationID"
    private let polarMachineKey     = "SimpleDictation.polarMachineID"
    private let polarLastValidKey   = "SimpleDictation.polarLastValidAt"
    private let defaults = UserDefaults.standard

    @Published private(set) var state: LicenseState = .expired

    private init() {
        detectGrandfather()
        refresh()
        Task { await self.revalidatePolarIfNeeded() }
    }

    // MARK: Public surface used by the gates + menu

    /// True when premium features are allowed: licensed, grandfathered, OR still in trial.
    /// Only `.expired` is false. This is the ONE gate the rest of the app calls.
    var isUsable: Bool { if case .expired = state { return false }; return true }

    /// True only for a genuinely paid/grandfathered user (menu wording).
    var isLicensed: Bool { if case .licensed = state { return true }; return false }

    /// Grandfathered early users cannot deactivate; there is no seat to free.
    var isGrandfathered: Bool { defaults.bool(forKey: grandfatherKey) }

    /// Paid Polar or legacy licenses can be removed from this Mac.
    var canDeactivate: Bool { isLicensed && !isGrandfathered }

    /// The feature gate. `tag` is the NSMenuItem tag from setEngine.
    /// 601 = Apple Speech is ALWAYS free. Everything else is premium.
    func isPremiumEngine(tag: Int) -> Bool { tag != 601 }

    // MARK: Grandfather — pre-2.0 free users are licensed forever, no nag ever.
    //
    // Uses only keys WRITTEN on real v1.x use. dictationEngine is EXCLUDED: it defaults
    // to "apple" and is only persisted on change (app delegate, line 31-32), so a returning
    // user who never switched engines would not have it. These five are written by real use:
    //   enabledModifiers        (app delegate, line 27, toggleModifier)
    //   incrementalMode         (app delegate, line 120)
    //   clipboardCyclingEnabled (read app delegate, line 327; written by toggle)
    //   floatingMicSize         (StatusBarController.swift:560, setIconSize)
    //   dictationLocale         (StatusBarController.swift:442, selectLanguage)
    //
    // Decided ONCE, the first time 2.0 runs, and never asked again. 2.0 itself
    // writes these preferences during ordinary use, so re-checking on every
    // launch (as this did) made any trial user licensed forever the first time
    // they changed a setting and relaunched. The app delegate creates this object
    // before anything else at launch so nothing has been written yet.
    private func detectGrandfather() {
        guard !defaults.bool(forKey: grandfatherKey) else { return }
        // Only what is saved on disk counts, not registered defaults.
        let domain = Bundle.main.bundleIdentifier ?? "com.simpledictation.app"
        let returning = LicenseRules.isReturningV1User(
            persisted: defaults.persistentDomain(forName: domain) ?? [:],
            alreadyChecked: defaults.bool(forKey: grandfatherCheckedKey),
            hasTrialStart: defaults.object(forKey: firstRunKey) != nil,
            hasToken: !(defaults.string(forKey: tokenKey) ?? "").isEmpty)
        defaults.set(true, forKey: grandfatherCheckedKey)
        if returning { defaults.set(true, forKey: grandfatherKey) }
    }

    // MARK: Refresh (local cache; Polar revalidation runs separately)

    func refresh() {
        // 1. Grandfathered pre-2.0 free user -> licensed forever, no nag.
        if defaults.bool(forKey: grandfatherKey) {
            state = .licensed(email: "early supporter"); return
        }
        // 2. Stored SD1- token: verify Ed25519 locally. Existing paid/Reddit users stay unlocked.
        if let token = defaults.string(forKey: tokenKey), !token.isEmpty {
            if let claim = verifyToken(token) {
                let email = claim.email.isEmpty ? (defaults.string(forKey: emailKey) ?? "") : claim.email
                state = .licensed(email: email); return
            }
            // FAIL OPEN only if the embedded PUBLIC KEY itself won't parse (our build bug).
            if publicKeyLoadFailed() {
                state = .licensed(email: ""); return
            }
            defaults.removeObject(forKey: tokenKey)
        }
        // 3. Polar license cached on this Mac. Stay licensed through the offline grace window.
        if polarLicenseIsCachedAndWithinGrace() {
            state = .licensed(email: defaults.string(forKey: emailKey) ?? ""); return
        }
        // 4. Otherwise: trial or expired.
        state = trialState()
    }

    /// Re-check a stored Polar key against the Customer Portal API. Network failures
    /// keep the cached license until `offlineGraceDays` elapse.
    func revalidatePolarIfNeeded() async {
        guard !defaults.bool(forKey: grandfatherKey) else { return }
        if let token = defaults.string(forKey: tokenKey), verifyToken(token) != nil { return }
        guard let key = defaults.string(forKey: polarKeyKey), !key.isEmpty else { return }

        let result = await validatePolar(key: key)
        await MainActor.run {
            switch result {
            case .success(let email):
                self.defaults.set(Date(), forKey: self.polarLastValidKey)
                if !email.isEmpty { self.defaults.set(email, forKey: self.emailKey) }
                self.refresh()
            case .failure(.network), .failure(.notConfigured):
                self.refresh()   // grace window decides
            case .failure:
                // Polar said the key/activation is not valid. Drop the Polar cache.
                self.clearPolarLicense()
                self.refresh()
            }
        }
    }

    // MARK: Verification (CryptoKit, offline, over EXACT signed bytes)

    struct Claim: Decodable {
        let v: Int; let kid: String; let sku: String
        let email: String; let order: String; let iid: String
    }

    private func publicKeyLoadFailed() -> Bool {
        guard let raw = Data(base64Encoded: Self.publicKeyB64) else { return true }
        return (try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) == nil
    }

    private func verifyToken(_ token: String) -> Claim? {
        guard token.hasPrefix("SD1-") else { return nil }
        let parts = token.dropFirst(4).split(separator: ".", maxSplits: 1)
        guard parts.count == 2,
              let payload = Base32.decode(String(parts[0])),
              let sig     = Base32.decode(String(parts[1])),
              let pkRaw   = Data(base64Encoded: Self.publicKeyB64),
              let pub     = try? Curve25519.Signing.PublicKey(rawRepresentation: pkRaw),
              pub.isValidSignature(sig, for: payload),
              let claim   = try? JSONDecoder().decode(Claim.self, from: payload),
              claim.v == 1, claim.sku == "simpledictation"
        else { return nil }
        return claim
    }

    // MARK: Trial (soft clock-rollback guard; degrade never brick)

    private func trialState() -> LicenseState {
        if defaults.object(forKey: firstRunKey) == nil {
            defaults.set(Date(), forKey: firstRunKey)
        }
        let first   = defaults.object(forKey: firstRunKey) as? Date ?? Date()
        let elapsed = max(0, Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0)
        let seen    = max(elapsed, defaults.integer(forKey: maxDaysKey))
        defaults.set(seen, forKey: maxDaysKey)
        let left = trialDays - seen
        return left > 0 ? .trial(daysLeft: left) : .expired
    }

    // MARK: Activate

    func activate(code rawCode: String, email userEmail: String = "") async -> Result<Void, LicenseError> {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.serverRejected("Enter a license code.")) }

        // Pasted SD1- token from an earlier Worker activation: verify locally, no network.
        if trimmed.uppercased().hasPrefix("SD1-") {
            return await activateLegacyToken(trimmed)
        }
        // Temporary SD42 Cloudflare Worker fallback so existing buyers and Reddit keys still work.
        if looksLikeSD42(trimmed) {
            return await activateLegacyWorker(code: trimmed, email: userEmail)
        }
        return await activatePolar(key: trimmed)
    }

    // MARK: Deactivate this Mac

    func deactivate() async -> Result<Void, LicenseError> {
        if defaults.bool(forKey: grandfatherKey) {
            return .failure(.serverRejected("This Mac is unlocked as an early supporter. There is nothing to deactivate."))
        }

        if let key = defaults.string(forKey: polarKeyKey), !key.isEmpty,
           let activationID = defaults.string(forKey: polarActivationKey),
           !activationID.isEmpty, activationID != "unrestricted" {
            let result = await deactivatePolar(key: key, activationID: activationID)
            switch result {
            case .success:
                break
            case .failure(.network):
                return .failure(.network)
            case .failure(.serverRejected(let message)):
                // 404 means the activation is already gone; still clear local state.
                let lower = message.lowercased()
                if lower.contains("not found") || lower.contains("resourcenotfound") { break }
                return .failure(.serverRejected(message))
            case .failure(let other):
                return .failure(other)
            }
        }

        await MainActor.run {
            self.clearPolarLicense()
            self.defaults.removeObject(forKey: self.tokenKey)
            self.defaults.removeObject(forKey: self.emailKey)
            self.refresh()
        }
        return .success(())
    }

    // MARK: Polar Customer Portal API (no access token)

    private func activatePolar(key rawKey: String) async -> Result<Void, LicenseError> {
        guard Self.polarOrganizationLooksConfigured else { return .failure(.notConfigured) }
        let key = normalizePolarKey(rawKey)
        guard !key.isEmpty else { return .failure(.serverRejected("Enter a license code.")) }

        // Same key already activated on this Mac: validate instead of burning another seat.
        if defaults.string(forKey: polarKeyKey) == key,
           let existing = defaults.string(forKey: polarActivationKey), !existing.isEmpty {
            switch await validatePolar(key: key) {
            case .success(let email):
                persistPolarSuccess(key: key, activationID: existing, email: email)
                await MainActor.run { self.refresh() }
                return .success(())
            case .failure(.network):
                return .failure(.network)
            case .failure:
                break   // activation missing or stale; fall through and activate again
            }
        }

        let machine = machineCondition()
        let body: [String: Any] = [
            "key": key,
            "organization_id": Self.polarOrganizationID,
            "label": deviceLabel(),
            "conditions": ["machine_id": machine],
            "meta": ["app": "SimpleDictation"]
        ]

        switch await polarPOST(path: "/v1/customer-portal/license-keys/activate", body: body) {
        case .failure(let error):
            // Benefit without Limit Activations returns 403. Validate the key directly in that case.
            if activationsAreDisabled(error) {
                switch await validatePolar(key: key) {
                case .success(let email):
                    persistPolarSuccess(key: key, activationID: "unrestricted", email: email)
                    await MainActor.run { self.refresh() }
                    return .success(())
                case .failure(let validateError):
                    return .failure(validateError)
                }
            }
            return .failure(error)
        case .success(let payload):
            guard let activationID = payload["id"] as? String, !activationID.isEmpty else {
                return .failure(.badToken)
            }
            let email = polarEmail(from: payload)
            persistPolarSuccess(key: key, activationID: activationID, email: email)

            // Confirm the new activation validates with the same machine condition.
            switch await validatePolar(key: key) {
            case .success(let validatedEmail):
                persistPolarSuccess(key: key, activationID: activationID,
                                    email: firstNonEmpty(validatedEmail, email))
                await MainActor.run { self.refresh() }
                return .success(())
            case .failure(.network):
                // Activation succeeded; cache it and let the next online check confirm.
                defaults.set(Date(), forKey: polarLastValidKey)
                await MainActor.run { self.refresh() }
                return .success(())
            case .failure(let error):
                clearPolarLicense()
                return .failure(error)
            }
        }
    }

    private func validatePolar(key: String) async -> Result<String, LicenseError> {
        guard Self.polarOrganizationLooksConfigured else { return .failure(.notConfigured) }
        var body: [String: Any] = [
            "key": key,
            "organization_id": Self.polarOrganizationID,
            "conditions": ["machine_id": machineCondition()]
        ]
        if let activationID = defaults.string(forKey: polarActivationKey),
           !activationID.isEmpty, activationID != "unrestricted" {
            body["activation_id"] = activationID
        }
        if !Self.polarBenefitID.isEmpty { body["benefit_id"] = Self.polarBenefitID }

        switch await polarPOST(path: "/v1/customer-portal/license-keys/validate", body: body) {
        case .failure(let error):
            return .failure(error)
        case .success(let payload):
            let status = (payload["status"] as? String) ?? ""
            guard status == "granted" else {
                return .failure(.serverRejected("This license is no longer active."))
            }
            return .success(polarEmail(from: payload))
        }
    }

    private func deactivatePolar(key: String, activationID: String) async -> Result<Void, LicenseError> {
        guard Self.polarOrganizationLooksConfigured else { return .failure(.notConfigured) }
        let body: [String: Any] = [
            "key": key,
            "organization_id": Self.polarOrganizationID,
            "activation_id": activationID
        ]
        switch await polarPOST(path: "/v1/customer-portal/license-keys/deactivate", body: body, allowEmptyBody: true) {
        case .success:
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    private func polarPOST(path: String, body: [String: Any], allowEmptyBody: Bool = false) async -> Result<[String: Any], LicenseError> {
        guard let url = URL(string: "\(Self.polarAPIBaseURL)\(path)") else { return .failure(.network) }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // Pin the API version. Required on sandbox; sent on production too so the contract stays stable.
        req.setValue(Self.polarAPIVersion, forHTTPHeaderField: "Polar-Version")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 204 || (allowEmptyBody && (200...299).contains(status) && data.isEmpty) {
                return .success([:])
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            switch status {
            case 200:
                return .success(json)
            case 403:
                let detail = polarDetail(json)
                let lower = detail.lowercased()
                if lower.contains("limit") || lower.contains("maximum") || lower.contains("already") {
                    return .failure(.alreadyActivated)
                }
                return .failure(.serverRejected(detail))
            case 404:
                let detail = polarDetail(json)
                return .failure(.serverRejected(detail.isEmpty ? "Not found" : detail))
            case 400, 401, 409, 410, 422, 429:
                return .failure(.serverRejected(polarDetail(json)))
            default:
                return .failure(.network)
            }
        } catch {
            return .failure(.network)
        }
    }

    private func persistPolarSuccess(key: String, activationID: String, email: String) {
        defaults.set(key, forKey: polarKeyKey)
        defaults.set(activationID, forKey: polarActivationKey)
        defaults.set(machineCondition(), forKey: polarMachineKey)
        defaults.set(Date(), forKey: polarLastValidKey)
        if !email.isEmpty { defaults.set(email, forKey: emailKey) }
    }

    private func clearPolarLicense() {
        defaults.removeObject(forKey: polarKeyKey)
        defaults.removeObject(forKey: polarActivationKey)
        defaults.removeObject(forKey: polarMachineKey)
        defaults.removeObject(forKey: polarLastValidKey)
    }

    private func polarLicenseIsCachedAndWithinGrace() -> Bool {
        guard let key = defaults.string(forKey: polarKeyKey), !key.isEmpty,
              let activation = defaults.string(forKey: polarActivationKey), !activation.isEmpty
        else { return false }
        // Machine condition stored at activation must still match this Mac.
        if let stored = defaults.string(forKey: polarMachineKey), !stored.isEmpty, stored != machineCondition() {
            return false
        }
        guard let last = defaults.object(forKey: polarLastValidKey) as? Date else {
            // Activated but never stamped: treat as licensed until the first revalidation returns.
            return true
        }
        let days = Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0
        return days <= Self.offlineGraceDays
    }

    private func polarEmail(from payload: [String: Any]) -> String {
        if let customer = payload["customer"] as? [String: Any],
           let email = customer["email"] as? String, !email.isEmpty {
            return email
        }
        if let license = payload["license_key"] as? [String: Any] {
            if let customer = license["customer"] as? [String: Any],
               let email = customer["email"] as? String, !email.isEmpty {
                return email
            }
        }
        return defaults.string(forKey: emailKey) ?? ""
    }

    private func activationsAreDisabled(_ error: LicenseError) -> Bool {
        guard case .serverRejected(let detail) = error else { return false }
        let lower = detail.lowercased()
        return lower.contains("not enabled")
            || lower.contains("no activation")
            || lower.contains("activations are disabled")
            || lower.contains("does not have activation")
            || (lower.contains("activation") && lower.contains("limit") && lower.contains("not"))
    }

    private func polarDetail(_ json: [String: Any]) -> String {
        if let detail = json["detail"] as? String { return detail }
        if let items = json["detail"] as? [[String: Any]] {
            let msgs = items.compactMap { $0["msg"] as? String }.filter { !$0.isEmpty }
            if !msgs.isEmpty { return msgs.joined(separator: " ") }
        }
        if let error = json["error"] as? String { return error }
        return ""
    }

    private func normalizePolarKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: Legacy SD1- token + SD42 Worker fallback

    private func activateLegacyToken(_ token: String) async -> Result<Void, LicenseError> {
        guard let claim = verifyToken(token) else { return .failure(.badToken) }
        defaults.set(token, forKey: tokenKey)
        if !claim.email.isEmpty { defaults.set(claim.email, forKey: emailKey) }
        await MainActor.run { self.refresh() }
        return .success(())
    }

    private func activateLegacyWorker(code rawCode: String, email userEmail: String) async -> Result<Void, LicenseError> {
        let code = rawCode.uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        guard !code.isEmpty else { return .failure(.serverRejected("Enter a license code.")) }
        guard let url = URL(string: "\(Self.workerBaseURL)/v1/activate") else { return .failure(.network) }

        struct Body: Encodable { let code: String; let device_id: String; let email: String }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONEncoder().encode(Body(code: code, device_id: deviceID(), email: userEmail))

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            struct R: Decodable { let token: String?; let email: String?; let error: String?; let message: String? }
            let decoded = (try? JSONDecoder().decode(R.self, from: data)) ?? R(token: nil, email: nil, error: nil, message: nil)

            switch status {
            case 200:
                guard let token = decoded.token, !token.isEmpty else { return .failure(.badToken) }
                guard let claim = verifyToken(token) else { return .failure(.badToken) }
                defaults.set(token, forKey: tokenKey)
                let stored = firstNonEmpty(decoded.email, claim.email, userEmail)
                defaults.set(stored, forKey: emailKey)
                await MainActor.run { self.refresh() }
                return .success(())
            case 409:
                if let message = decoded.message, !message.isEmpty { return .failure(.serverRejected(message)) }
                return .failure(.alreadyActivated)
            case 400, 403, 404, 410, 422, 429:
                return .failure(.serverRejected(decoded.message ?? ""))
            default:
                return .failure(.network)
            }
        } catch {
            return .failure(.network)
        }
    }

    private func looksLikeSD42(_ raw: String) -> Bool {
        let canon = raw.uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        return canon.hasPrefix("SD42") && canon.count == 16
    }

    // MARK: Device id — IOPlatformUUID (stable across reboots/OS updates); persisted-UUID fallback.
    // Used as the Polar machine condition and as the legacy Worker device_id.

    private func deviceID() -> String {
        if let cached = defaults.string(forKey: deviceIDKey), !cached.isEmpty { return cached }
        var id = UUID().uuidString
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        if service != 0 {
            if let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString,
                              kCFAllocatorDefault, 0)?.takeRetainedValue() as? String, !uuid.isEmpty {
                id = uuid
            }
            IOObjectRelease(service)
        }
        defaults.set(id, forKey: deviceIDKey)
        return id
    }

    /// Stable machine condition sent on Polar activate / validate.
    private func machineCondition() -> String { deviceID() }

    private func deviceLabel() -> String {
        let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Mac" : name
    }

    private func firstNonEmpty(_ candidates: String?...) -> String {
        for c in candidates { if let c = c, !c.isEmpty { return c } }
        return ""
    }
}
