import SwiftUI

/// The menu bar popover.
struct PanelView: View {
    @ObservedObject var monitor: Monitor
    @State private var showSettings = false
    @State private var showAllRuns = false

    var body: some View {
        let s = monitor.snapshot
        VStack(alignment: .leading, spacing: 12) {
            header(s)
            hero(s)
            if showSettings { SettingsSection(monitor: monitor) }
            if let error = Config.error {
                Text(error).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.failed).lineLimit(3)
            }
            if let notice = monitor.notice {
                Text(notice)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(2)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    StatTile(title: "Power", symbol: "bolt.fill", value: Format.watts(s.powerWatts),
                             sub: Config.shared.homeAssistant == nil && s.powerWatts == nil ? "Not set up" : "At the wall", tint: Palette.amber, active: s.powerWatts != nil)
                    StatTile(title: "Memory", symbol: "memorychip", value: s.memoryText.components(separatedBy: " / ").first ?? "–",
                             sub: s.activity?.memory_pressure.map { "of \(Format.gb($0.hard_bytes))" }, tint: Palette.memory,
                             active: s.state != .offline && s.state != .idle)
                }
                GridRow {
                    StatTile(title: "Today", symbol: "text.bubble", value: s.usage.map { Format.count($0.total_tokens) } ?? "–",
                             sub: s.usage.map { "\($0.requests) requests" }, tint: Palette.blue)
                    StatTile(title: "Avg speed", symbol: "speedometer",
                             value: s.usage?.generation_tps.map { "\(Int($0.rounded())) tok/s" } ?? "–",
                             sub: s.usage?.prefill_tps.map { "reads \(Format.count($0)) tok/s" }, tint: Palette.ready)
                }
            }
            recentCallers(s)
            footer
        }
        .padding(14)
        .frame(width: 360)
        .background(Backdrop())
        .environment(\.colorScheme, .dark)
    }

    private func header(_ s: Snapshot) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("oMLX").font(.system(size: 16, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(s.state == .offline ? Palette.failed : Palette.ready).frame(width: 6, height: 6)
                    Text(s.state == .offline ? "Server down" : "Server up · \(Host.current().localizedName ?? "this Mac")")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            iconButton("arrow.clockwise", help: "Refresh") { monitor.refresh() }
            iconButton("gearshape", help: "Preferences") { showSettings.toggle() }
        }
    }

    private func hero(_ s: Snapshot) -> some View {
        HStack(spacing: 14) {
            Dial(s: s, size: 92)
            VStack(alignment: .leading, spacing: 4) {
                StatePill(state: s.state)
                Text(s.modelName)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(s.detail)
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                if let caller = s.callers?.first {
                    usedBy(caller, others: (s.callers?.count ?? 1) - 1)
                } else if s.state == .ready, let last = s.recentRuns?.first {
                    Text("Last used by \(last.caller.name), \(last.end, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                if s.state == .prefilling, s.prefillSpeed > 0 {
                    Text("\(Format.count(s.prefillSpeed)) tok/s read")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.blue).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func usedBy(_ caller: Caller, others: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "person.fill").font(.system(size: 9, weight: .semibold))
                Text(others > 0 ? "\(caller.name) +\(others)" : caller.name)
                    .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Palette.blue)
            if !caller.origin.isEmpty {
                Text(caller.origin).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help("Used by \(caller.name) \(caller.origin)")
    }

    @ViewBuilder private func recentCallers(_ s: Snapshot) -> some View {
        let runs = s.recentRuns ?? []
        if !runs.isEmpty || monitor.historyError != nil {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Recent callers").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    if runs.count > 4 {
                        Button(showAllRuns ? "Show fewer" : "Show all") { showAllRuns.toggle() }
                            .buttonStyle(.borderless).font(.system(size: 11, weight: .medium))
                    }
                }
                if let error = monitor.historyError {
                    Text(error).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.failed).lineLimit(2)
                }
                if showAllRuns {
                    ScrollView {
                        LazyVStack(spacing: 7) { ForEach(runs, id: \.self) { RunRow(run: $0) } }
                    }
                    .frame(height: 260)
                } else {
                    ForEach(runs.prefix(4), id: \.self) { RunRow(run: $0) }
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
    }

    private var footer: some View {
        HStack {
            Button { NSWorkspace.shared.open(monitor.dashboardLink) } label: {
                Label("Open dashboard", systemImage: "macwindow.on.rectangle")
            }
            Spacer()
            if let label = Config.shared.launchdLabel {
                Button { monitor.restartServer() } label: { Text("Restart server") }
                    .help("launchctl kickstart \(label)")
            }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    private func iconButton(_ symbol: String, help: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(on ? 0.18 : 0.08)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// One line of the history: who and from where, on which model, when, and how many requests.
struct RunRow: View {
    var run: CallerRun

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(run.caller.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(Format.span(run.start, run.end)).font(.system(size: 11, weight: .medium)).fixedSize()
            }
            HStack {
                Text([run.caller.origin, Format.modelName(run.model)].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(max(1, run.requests)) req").fixedSize()
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .help("\(run.caller.name) · \(run.caller.origin) · \(run.model)")
    }
}

/// Preferences inside the popover: the server URL the dashboard and polling follow, and the API
/// key saved in the keychain so the dashboard opens logged in.
struct SettingsSection: View {
    @ObservedObject var monitor: Monitor
    @State private var base = ""
    @State private var key = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dashboard URL")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            TextField("http://127.0.0.1:8000", text: $base)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .onSubmit(save)
            Text("API key")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            SecureField("Saved in the keychain; empty uses the server's own settings", text: $key)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .onSubmit(save)
            if let error {
                Text(error).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.failed)
            }
            Text(monitor.savedKey == nil
                 ? "No saved key: the dashboard may ask you to log in."
                 : "Key saved: the dashboard and widget open logged in.")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.06)))
        .onAppear { base = monitor.serverBase; key = monitor.savedKey ?? "" }
    }

    private func save() {
        error = monitor.updateServerBase(base) ?? monitor.saveAPIKey(key)
        if error == nil { monitor.show("Preferences saved") }
    }
}
