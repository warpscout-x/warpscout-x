import Foundation
import Observation
import WarpScoutCore

struct Filters: Codable, Equatable {
    var includeNodes = ""
    var excludeNodes = "DME"
    var includeExit = ""
    var excludeExit = ""
    var sort = "quality"
}

struct ScanRow: Decodable, Identifiable {
    let endpoint: String
    let status: String
    let message: String
    let exit: String?
    let colo: String?
    let city: String?
    let colo_country: String?
    let rtt_ms: Double?
    let loss_pct: Double?
    let speed_mbps: Double?
    let speed_attempted: Bool
    let config: String?

    var id: String { endpoint }
    var filename: String {
        "warpscout-" + endpoint.replacingOccurrences(of: ":", with: "-") + ".conf"
    }
}

struct ScanSnapshot: Decodable {
    let total: Int
    let complete: Int
    let working: Int
    let failed: Int
    let torn: Int
    let done: Bool
    let canceled: Bool
    let port_checks_total: Int
    let port_checks_complete: Int
    let rows: [ScanRow]
    let speed_enabled: Bool
    let speed_total: Int
    let speed_complete: Int

    var visibleWorking: Int { rows.filter { $0.status == "ok" }.count }
    var filtered: Int { complete - rows.count }
}

@MainActor @Observable
final class ScoutModel {
    var count = 12
    var workers = 2
    var timeout = 15
    var port = 0
    var durability = true
    var measureSpeed = false
    var filters = Filters()
    private(set) var awg = AWGSettings()
    private(set) var hasAccount = false
    private(set) var accountSaved = false
    private(set) var keychainReady = false
    private(set) var scan: ScanSnapshot?
    private(set) var busy = false
    var message: String?

    func restoreAccount() {
        guard !hasAccount, !busy else { return }
        do {
            if let data = try AccountStore.load() {
                if let error = try loadIntoCore(data) {
                    message = error
                    return
                }
                hasAccount = true
                accountSaved = true
            }
            keychainReady = true
        } catch {
            message = "Keychain is unavailable. Unlock the iPhone and retry."
        }
    }

    func importAccount(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let prior = copyAndFree(WarpProbeAccount())
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: 65_537) ?? Data()
            if let error = try loadIntoCore(data) {
                message = error
                return
            }
            guard let normalized = copyAndFree(WarpProbeAccount()) else { throw CocoaError(.coderReadCorrupt) }
            try AccountStore.save(Data(normalized.utf8))
            hasAccount = true
            accountSaved = true
            scan = nil
            message = "WARP account saved."
        } catch {
            if let prior {
                _ = try? loadIntoCore(Data(prior.utf8))
            } else {
                _ = copyAndFree(WarpProbeClear())
            }
            message = "Could not import and save the selected account."
        }
    }

    func deleteAccount() {
        do {
            try AccountStore.delete()
            if let error = copyAndFree(WarpProbeClear()) {
                message = error
                return
            }
            hasAccount = false
            accountSaved = false
            keychainReady = true
            scan = nil
            message = "WARP account removed from this device."
        } catch {
            message = "Could not remove the account from Keychain."
        }
    }

    func register() {
        if let error = copyAndFree(WarpProbeRegister()) {
            message = error
            return
        }
        busy = true
        message = "Registering…"
        Task { @MainActor in
            while true {
                if let json = copyAndFree(WarpProbeResult()) {
                    busy = false
                    let reply = try? JSONDecoder().decode(RegistrationReply.self, from: Data(json.utf8))
                    if reply?.status == "registered" {
                        hasAccount = true
                        saveActiveAccount()
                    } else {
                        message = reply?.message ?? "Could not read the registration result."
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    func saveActiveAccount() {
        guard let json = copyAndFree(WarpProbeAccount()) else { return }
        do {
            try AccountStore.save(Data(json.utf8))
            accountSaved = true
            message = "WARP account saved."
        } catch {
            message = "Account is loaded for this session. Keychain could not save it."
        }
    }

    func applyAWG(_ settings: AWGSettings) -> String? {
        guard let request = settings.encoded() else { return "Could not read the AmneziaWG settings." }
        let error = request.withCString { copyAndFree(WarpValidateAWG(UnsafeMutablePointer(mutating: $0))) }
        if error == nil { awg = settings }
        return error
    }

    func startScan() {
        guard let request = encodedFilters(), let settings = awg.encoded() else { return }
        let status = request.withCString { filter in
            settings.withCString { awg in
                WarpScanStart(Int32(count), Int32(workers), Int32(timeout), Int32(port),
                              durability ? 1 : 0, measureSpeed ? 1 : 0,
                              UnsafeMutablePointer(mutating: filter), UnsafeMutablePointer(mutating: awg))
            }
        }
        if let error = copyAndFree(status) {
            message = error
            return
        }
        scan = nil
        message = nil
        busy = true
        Task { @MainActor in
            while busy {
                refreshScan()
                if let scan, scan.done {
                    busy = false
                    if scan.canceled {
                        message = "Scan canceled."
                    }
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    func refreshScan() {
        guard let request = encodedFilters() else { return }
        let pointer = request.withCString { WarpScanSnapshot(UnsafeMutablePointer(mutating: $0)) }
        guard let json = copyAndFree(pointer),
              let snapshot = try? JSONDecoder().decode(ScanSnapshot.self, from: Data(json.utf8))
        else { return }
        scan = snapshot
    }

    private func encodedFilters() -> String? {
        guard let encoded = try? JSONEncoder().encode(filters) else { return nil }
        return String(decoding: encoded, as: UTF8.self)
    }

    func cancel() { WarpProbeCancel() }

    private func loadIntoCore(_ data: Data) throws -> String? {
        guard data.count <= 65_536 else { throw CocoaError(.fileReadTooLarge) }
        return data.withUnsafeBytes { bytes in
            copyAndFree(WarpProbeImport(UnsafeMutablePointer(mutating: bytes.bindMemory(to: CChar.self).baseAddress), Int32(data.count)))
        }
    }

    private func copyAndFree(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        defer { WarpProbeFree(pointer) }
        return String(cString: pointer)
    }

    private struct RegistrationReply: Decodable {
        let status: String
        let message: String
    }
}
