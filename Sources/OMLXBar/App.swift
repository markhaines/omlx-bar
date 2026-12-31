import AppKit
import SwiftUI

@main
struct OMLXBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var monitor = Monitor.shared

    init() {
        if CommandLine.arguments.contains("--self-check") {
            SelfCheck.run()
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            SelfCheck.render(to: CommandLine.arguments[i + 1])
            exit(0)
        }
        WidgetFeed.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(monitor: monitor)
        } label: {
            let s = monitor.snapshot
            HStack(spacing: 4) {
                Image(nsImage: MenuBarIcon.image(s.state)).accessibilityLabel("oMLX Bar, \(s.state.title)")
                if !s.menuBarText.isEmpty { Text(s.menuBarText).monospacedDigit() }
            }
        }
        .menuBarExtraStyle(.window)
    }
}

extension Monitor {
    @MainActor static let shared = Monitor()
}

/// Handles omlxbar://dashboard, the widget's tap link: the app builds the logged-in dashboard link itself, so
/// the API key never leaves it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) { Monitor.shared.saveHistory() }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "omlxbar" && url.host == "dashboard" {
            Task { @MainActor in NSWorkspace.shared.open(Monitor.shared.dashboardLink) }
        }
    }
}

/// `OMLXBar --self-check`: decodes a recorded activity payload and checks the state the views derive from it.
enum SelfCheck {
    static func run() {
        let g = snap(generating)
        precondition(g.state == .generating, "generating state")
        precondition(g.tokensPerSecond == 71.5, "speeds sum over requests")
        precondition(g.menuBarText == "72 tok/s", "menu bar text rounds")
        precondition(g.detail == "2 requests · 1 queued", "detail line")
        let p = snap(prefilling)
        precondition(p.state == .prefilling && p.dialProgress == 0.25 && p.menuBarText == "25%", "prefill progress")
        precondition(snap(idle).state == .idle, "no model is idle")
        precondition(Snapshot().state == .offline, "unreachable is offline")
        let r = WidgetFeed.parse(Data("POST /unload HTTP/1.1\r\nHost: 127.0.0.1:47823\r\nX-OMLX-Bar-Token: abc\r\n\r\n".utf8))
        precondition(r.method == "POST" && r.path == "/unload", "feed request line")
        precondition(r.headers["host"] == "127.0.0.1:47823" && r.headers["x-omlx-bar-token"] == "abc", "feed headers")
        let base = URL(string: "http://host:8000/omlx/")!
        precondition(URL(string: "admin/api/activity", relativeTo: base)!.absoluteString
                     == "http://host:8000/omlx/admin/api/activity", "base path kept")
        var s = snap(generating); s.feedToken = "t"
        let fed = String(decoding: try! JSONEncoder().encode(s), as: UTF8.self)
        precondition(!fed.contains("auto-login") && !fed.contains("dashboardURL"), "no login link in the feed")
        CallerCheck.run()
        MainActor.assumeIsolated { CallerCheck.disk() }
        print("self-check ok")
    }

    static let generating = """
        {"active_models":{"models":[{"id":"Qwen4-35B-A3B-oQ3e-mtp","is_loading":false,"active_requests":2,
        "generating":[{"tokens_per_second":41.5,"generated_tokens":120},{"tokens_per_second":30.0}],"prefilling":[],
        "idle_seconds":0,"ttl_remaining_seconds":900}],"memory_pressure":{"current_bytes":17000000000,
        "hard_bytes":27079768801,"pressure_level":"ok"},"total_active_requests":2,"total_waiting_requests":1}}
        """
    static let prefilling = """
        {"active_models":{"models":[{"id":"m","prefilling":[{"processed":250,"total":1000,"speed":600}],"generating":[]}],
        "total_active_requests":1}}
        """
    static let loaded = """
        {"active_models":{"models":[{"id":"Swift-Inkling-2-Mini-oQ4e","ttl_remaining_seconds":850}],"total_active_requests":0}}
        """
    static let idle = """
        {"active_models":{"models":[],"memory_pressure":{"current_bytes":0,"hard_bytes":100}}}
        """

    static func snap(_ json: String) -> Snapshot {
        var s = Snapshot()
        s.reachable = true
        s.activity = try! JSONDecoder().decode(ActivityResponse.self, from: Data(json.utf8)).active_models
        s.usage = UsageTotals(requests: 17, total_tokens: 729_745, generation_tps: 72.5, prefill_tps: 621)
        return s
    }

    static func withPower(_ s: Snapshot) -> Snapshot { var s = s; s.powerWatts = 96; return s }

    /// `OMLXBar --render DIR`: PNGs of the card and popover in each state, to check the look without a screen.
    @MainActor static func render(to dir: String) {
        var used = withPower(snap(generating)), ready = snap(loaded)
        used.recentRuns = CallerCheck.sampleRuns(Date())
        used.callers = [used.recentRuns![0].caller]
        ready.recentRuns = used.recentRuns
        let states: [(String, Snapshot)] = [("generating", used), ("ready", ready), ("prefilling", snap(prefilling)),
                                            ("idle", snap(idle)), ("offline", Snapshot())]
        for (name, s) in states {
            let m = Monitor(preview: s)
            let tile = { (v: AnyView, w: CGFloat, h: CGFloat) in
                AnyView(v.padding(16).frame(width: w, height: h).background(Backdrop())
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).environment(\.colorScheme, .dark))
            }
            let now = s.updatedAt.addingTimeInterval(name == "idle" ? 300 : 0)  // idle shows the age line
            for (kind, view) in [("small", tile(AnyView(SmallWidgetView(s: s, date: now)), 170, 170)),
                                 ("medium", tile(AnyView(MediumWidgetView(s: s, date: now)), 364, 170)),
                                 ("panel", AnyView(PanelView(monitor: m)))] {
                let r = ImageRenderer(content: view)
                r.scale = 2
                guard let img = r.nsImage, let tiff = img.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                try? png.write(to: URL(fileURLWithPath: "\(dir)/\(kind)-\(name).png"))
            }
        }
        // The menu bar icon in each state, at 8x.
        for state in [ServerState.idle, .generating, .loading, .offline] {
            let r = ImageRenderer(content: Image(nsImage: MenuBarIcon.image(state)).foregroundStyle(.black).padding(2).background(.white))
            r.scale = 8
            guard let tiff = r.nsImage?.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: URL(fileURLWithPath: "\(dir)/menubar-\(state).png"))
        }
        print("rendered to \(dir)")
    }
}
