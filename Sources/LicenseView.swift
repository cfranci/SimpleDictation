import SwiftUI
import AppKit

/// Settings > License: shows where the user stands and takes a license code.
struct LicensePage: View {
    @ObservedObject private var license = LicenseManager.shared
    @State private var code = ""
    @State private var busy = false
    @State private var deactivating = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(tint)
            Text(detail)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !license.isLicensed {
                HStack {
                    TextField("SD-<UUID>", text: $code)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(activate)
                    Button(busy ? "Activating…" : "Activate", action: activate)
                        .disabled(busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Buy a license for $4.20") { NSWorkspace.shared.open(LicenseManager.buyURL) }
                Button("Find my license key") { NSWorkspace.shared.open(LicenseManager.customerPortalURL) }
                Text("After you buy, Polar emails the key and shows it in the Customer Portal. Activating contacts Polar once for this Mac. The app then rechecks the license online and keeps working offline for \(LicenseManager.offlineGraceDays) days if Polar cannot be reached. Existing SD42- keys still activate during the transition.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if license.canDeactivate {
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(deactivating ? "Deactivating…" : "Deactivate this Mac", action: deactivate)
                    .disabled(deactivating)
                Text("Deactivating frees this Mac so the same key can be used on another machine. You can activate again later with the same key.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .onAppear {
            Task { await LicenseManager.shared.revalidatePolarIfNeeded() }
        }
    }

    private var title: String {
        switch license.state {
        case .licensed:            return "Licensed"
        case .trial(let daysLeft): return daysLeft == 1 ? "Trial: 1 day left" : "Trial: \(daysLeft) days left"
        case .expired:             return "Trial ended"
        }
    }

    private var icon: String {
        switch license.state {
        case .licensed: return "checkmark.seal.fill"
        case .trial:    return "clock.fill"
        case .expired:  return "lock.fill"
        }
    }

    private var tint: Color {
        switch license.state {
        case .licensed: return .green
        case .trial:    return .primary
        case .expired:  return .orange
        }
    }

    private var detail: String {
        switch license.state {
        case .licensed(let email):
            if email == "early supporter" {
                return "You used SimpleDictation while it was free, so every engine stays unlocked for you. Thank you."
            }
            return email.isEmpty ? "Every engine is unlocked. Thank you for buying SimpleDictation."
                                 : "Every engine is unlocked. Licensed to \(email)."
        case .trial:
            return "Every engine is unlocked during the trial. When it ends, Apple Speech stays free and a license unlocks the rest for good."
        case .expired:
            return "Apple Speech still works. A license unlocks the Whisper, Moonshine and Whistle engines for good."
        }
    }

    private func activate() {
        guard !busy else { return }
        busy = true
        message = nil
        let entered = code
        Task {
            let result = await LicenseManager.shared.activate(code: entered)
            await MainActor.run {
                busy = false
                if case .failure(let error) = result { message = error.localizedDescription } else { code = "" }
            }
        }
    }

    private func deactivate() {
        guard !deactivating else { return }
        deactivating = true
        message = nil
        Task {
            let result = await LicenseManager.shared.deactivate()
            await MainActor.run {
                deactivating = false
                if case .failure(let error) = result { message = error.localizedDescription }
            }
        }
    }
}
