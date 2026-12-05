import SwiftUI
import UniformTypeIdentifiers

@main
struct WarpScoutApp: App {
    var body: some Scene {
        WindowGroup {
            ScoutView()
        }
    }
}

private struct ScoutView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = ScoutModel()
    @State private var accountAction: AccountAction?
    @State private var importing = false
    @State private var share: ProfileShare?
    @State private var initialized = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                accountSection
                Section {
                    LabeledContent("Protocol", value: "AmneziaWG · IPv4")
                    Stepper("Endpoints: \(model.count)", value: $model.count, in: 1...24)
                    Stepper("Workers: \(model.workers)", value: $model.workers, in: 1...3)
                    Stepper("Timeout: \(model.timeout) s per attempt", value: $model.timeout, in: 8...30)
                    Picker("UDP port", selection: $model.port) {
                        Text("Auto").tag(0)
                        ForEach([2408, 500, 1701, 4500], id: \.self) { Text(String($0)).tag($0) }
                    }
                    NavigationLink {
                        AWGSettingsView(settings: model.awg, apply: model.applyAWG)
                    } label: {
                        LabeledContent("AmneziaWG settings", value: model.awg.summary)
                    }
                    Toggle("Measure tunnel RTT and loss", isOn: $model.durability)
                    Toggle("Measure download speed", isOn: $model.measureSpeed)
                } header: {
                    Text("Scan settings")
                } footer: {
                    if model.measureSpeed {
                        Text("Speed tests run one at a time after the scan and can download up to 16 MiB per eligible endpoint.")
                    } else {
                        Text("Each endpoint must pass the in-tunnel HTTPS check. Direct endpoint RTT is unavailable.")
                    }
                }
                .disabled(model.busy)

                Section {
                    if model.busy {
                        Button("Cancel", role: .destructive, action: model.cancel)
                    } else {
                        Button("Start scan", action: model.startScan)
                            .disabled(!model.hasAccount)
                    }
                    if let scan = model.scan {
                        if scan.port_checks_total > 0 && scan.port_checks_complete < scan.port_checks_total && !scan.done {
                            ProgressView(value: Double(scan.port_checks_complete), total: Double(scan.port_checks_total)) {
                                Text("Discovering UDP ports")
                            }
                        }
                        ProgressView(value: Double(scan.complete), total: Double(scan.total)) {
                            Text("\(scan.complete) of \(scan.total) checked")
                        }
                        Text("\(scan.visibleWorking) working shown · \(scan.failed) failed · \(scan.torn) torn down")
                            .font(.subheadline)
                        if scan.filtered > 0 {
                            Text("\(scan.filtered) hidden by filters")
                                .font(.footnote)
                        }
                        if scan.speed_total > 0 {
                            ProgressView(value: Double(scan.speed_complete), total: Double(scan.speed_total)) {
                                Text("Speed tested: \(scan.speed_complete) of \(scan.speed_total)")
                            }
                        } else if scan.speed_enabled && scan.done && !scan.canceled {
                            Text("No eligible endpoints for the speed test.").font(.footnote)
                        }
                    }
                    if let message = model.message {
                        Text(message)
                    }
                }

                Section("Results filters") {
                    filterField("Include nodes (e.g. FRA, AMS)", value: $model.filters.includeNodes)
                    filterField("Exclude nodes", value: $model.filters.excludeNodes)
                    filterField("Include exit countries (e.g. DE, NL)", value: $model.filters.includeExit)
                    filterField("Exclude exit countries", value: $model.filters.excludeExit)
                    Picker("Sort working endpoints", selection: $model.filters.sort) {
                        Text("Loss, then tunnel RTT").tag("quality")
                        Text("Download speed").tag("speed")
                        Text("Endpoint").tag("endpoint")
                    }
                }
                .disabled(model.busy && model.measureSpeed)

                if let scan = model.scan {
                    resultSections(scan)
                }
            }
            .navigationTitle("WarpScout-X")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        AboutView()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("About WarpScout-X")
                }
            }
        }
        .task {
            guard !initialized else { return }
            initialized = true
            ProfileShare.cleanPreviousExports()
            model.restoreAccount()
        }
        .onChange(of: model.filters) { _, _ in
            if model.scan != nil { model.refreshScan() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.cancel() }
        }
        .alert(item: $accountAction) { action in
            switch action {
            case .register:
                Alert(title: Text("Register one WARP account?"),
                      primaryButton: .default(Text("Register"), action: model.register),
                      secondaryButton: .cancel())
            case .replace:
                Alert(title: Text("Replace the saved account?"),
                      primaryButton: .default(Text("Choose JSON")) { importing = true },
                      secondaryButton: .cancel())
            case .delete:
                Alert(title: Text("Remove the WARP account from this device?"),
                      primaryButton: .destructive(Text("Remove"), action: model.deleteAccount),
                      secondaryButton: .cancel())
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { outcome in
            switch outcome {
            case .success(let url): model.importAccount(from: url)
            case .failure: model.message = "Could not open the selected account file."
            }
        }
        .sheet(item: $share) { item in ProfileActivity(share: item) }
    }

    private var accountSection: some View {
        Section("WARP account") {
            if model.hasAccount {
                Text(model.accountSaved ? "Saved on this device" : "Loaded for this session")
                if !model.accountSaved {
                    Button("Retry saving to Keychain", action: model.saveActiveAccount)
                }
                Button("Replace from account JSON") { accountAction = .replace }
                Button("Remove account", role: .destructive) { accountAction = .delete }
            } else if model.keychainReady {
                Button("Register one account") { accountAction = .register }
                Button("Import account JSON") { importing = true }
            } else {
                Button("Retry loading Keychain", action: model.restoreAccount)
            }
        }
        .disabled(model.busy)
    }

    private func filterField(_ label: String, value: Binding<String>) -> some View {
        TextField(label, text: value)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
    }

    @ViewBuilder
    private func resultSections(_ scan: ScanSnapshot) -> some View {
        let working = scan.rows.filter { $0.status == "ok" }
        let rejected = scan.rows.filter { $0.status != "ok" }
        Section {
            if working.isEmpty {
                if !scan.done {
                    Text("Waiting for working results…")
                } else if !scan.canceled {
                    Text(scan.working > 0
                         ? "Filters hid all working endpoints. Review the filters or scan again."
                         : "No endpoints passed this scan.")
                    Button("Scan again", action: model.startScan)
                }
            }
            ForEach(working) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.endpoint).font(.body.monospacedDigit())
                        Text("Node \(row.colo ?? "Unknown") · Exit \(row.exit ?? "Unknown")")
                        if let location = [row.city, row.colo_country].compactMap({ $0 }).joined(separator: ", ").nonempty {
                            Text(location)
                        }
                        let rtt = row.rtt_ms.map { "\($0.formatted(.number.precision(.fractionLength(1)))) ms" } ?? "unmeasured"
                        let loss = row.loss_pct.map { "\($0.formatted(.number.precision(.fractionLength(0))))%" } ?? "unmeasured"
                        Text("Tunnel RTT \(rtt) · Loss \(loss)")
                        if let speed = row.speed_mbps {
                            Text("Download \(speed.formatted(.number.precision(.fractionLength(1)))) Mbps")
                        } else if row.speed_attempted {
                            Text("Download speed unavailable")
                        }
                    }
                    .font(.footnote)
                    Spacer()
                    if let config = row.config {
                        Button {
                            shareProfile(filename: row.filename, config: config)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.body)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Share profile for \(row.endpoint)")
                    }
                }
            }
        } header: {
            Text("Working endpoints")
        } footer: {
            if !working.isEmpty {
                Text("Each .conf file contains your WARP private key.")
            }
        }
        if !rejected.isEmpty {
            Section("Failed, torn down or canceled") {
                ForEach(rejected) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.endpoint).font(.body.monospacedDigit())
                        Text(row.message).font(.footnote)
                    }
                }
            }
        }
    }

    private func shareProfile(filename: String, config: String) {
        do {
            share = try ProfileShare(filename: filename, config: config)
        } catch {
            model.message = "Could not prepare the profile for sharing."
        }
    }

    private enum AccountAction: String, Identifiable {
        case register, replace, delete
        var id: String { rawValue }
    }
}

private extension String {
    var nonempty: String? { isEmpty ? nil : self }
}
