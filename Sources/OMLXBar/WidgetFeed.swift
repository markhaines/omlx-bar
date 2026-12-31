import Foundation
import Network
import WidgetKit

/// Hands the latest snapshot to the widget. The widget is sandboxed and the app is ad-hoc signed, so there is
/// no app group to share a file through: the widget asks this loopback-only listener instead.
@MainActor
final class WidgetFeed {
    static let shared = WidgetFeed()
    static let port: NWEndpoint.Port = 47823
    /// Per-launch secret for /unload, handed to the widget in the snapshot.
    nonisolated static let token = UUID().uuidString

    private var json = Data("{}".utf8)
    private var listener: NWListener?
    private var lastKey = ""
    private var lastState: ServerState?
    private var lastReload = Date.distantPast

    func start() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: Self.port)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params) else { NSLog("omlx-bar: widget feed could not listen"); return }
        l.newConnectionHandler = { [weak self] conn in
            Task { @MainActor in self?.serve(conn) }
        }
        l.start(queue: .main)
        listener = l
    }

    func publish(_ snapshot: Snapshot) {
        var s = snapshot
        s.recentRuns = nil  // the widget does not show the history, so it stays off the feed
        json = (try? JSONEncoder().encode(s)) ?? json
        // macOS rations widget reloads: a new state goes out at once, number changes at most once a minute.
        let key = "\(s.state)|\(s.modelName)|\(Int((s.powerWatts ?? -1) / 5))|\(Int(s.tokensPerSecond / 10))|\(s.callerText ?? "")"
        let stateChanged = s.state != lastState
        guard key != lastKey, stateChanged || Date().timeIntervalSince(lastReload) >= 60 else { return }
        lastKey = key
        lastState = s.state
        lastReload = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// GET returns the snapshot. POST /unload asks the app to force the unload, and only with the feed token.
    ///
    /// The listener is loopback-only, but a web page in any browser can still send requests to it, so:
    /// - the Host header must name the loopback address (stops DNS rebinding, which would let a page read the
    ///   snapshot and its token);
    /// - /unload must be a POST carrying the token in X-OMLX-Bar-Token, a header a page cannot set without a
    ///   CORS preflight that this listener never answers, and a value it cannot read.
    private func serve(_ conn: NWConnection) {
        conn.start(queue: .main)
        let body = json
        let hosts = ["127.0.0.1:\(Self.port)", "localhost:\(Self.port)"]
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            // Only the first chunk is read: the request line and headers fit in it.
            let request = Self.parse(data ?? Data())
            let (status, payload): (String, Data)
            if !hosts.contains(request.headers["host"] ?? "") {
                (status, payload) = ("403 Forbidden", Data())
            } else if request.path.hasPrefix("/unload") {
                if request.method != "POST" {
                    (status, payload) = ("405 Method Not Allowed", Data())
                } else if request.headers["x-omlx-bar-token"] != Self.token {
                    (status, payload) = ("403 Forbidden", Data())
                } else {
                    Task { @MainActor in Monitor.shared.forceUnload() }
                    (status, payload) = ("202 Accepted", Data())
                }
            } else {
                (status, payload) = ("200 OK", body)
            }
            let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    /// Request line and headers, header names lower-cased.
    nonisolated static func parse(_ data: Data) -> (method: String, path: String, headers: [String: String]) {
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return (first.first.map(String.init) ?? "", first.count > 1 ? String(first[1]) : "", headers)
    }
}
