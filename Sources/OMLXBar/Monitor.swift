import Foundation
import SwiftUI
import WidgetKit

// MARK: - Polling

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    /// Dashboard base URL, configurable in the popover's preferences: what the browser opens, never what the app polls.
    @Published private(set) var serverBase = Monitor.defaultBase
    /// API key saved in the keychain (empty: fall back to the server's own settings file).
    @Published private(set) var savedKey: String?
    /// One line of feedback in the popover after an unload or a save; clears itself.
    @Published private(set) var notice: String?

    nonisolated static let serverPort = 8000
    static let defaultBase = "http://127.0.0.1:\(serverPort)"
    private static let baseDefaultsKey = "serverBaseURL"
    private static let keyService = "omlx-bar-api-key"
    private let settingsPath = NSString(string: "~/.omlx/settings.json").expandingTildeInPath
    private var lastUsageFetch = Date.distantPast
    private var task: Task<Void, Never>?
    private var watch: CallerWatch?
    private var lastBusy = Date.distantPast
    /// Why the caller history is not being kept, if it is not.
    var historyError: String? { watch?.historyError }

    /// Always ends in "/", so relative paths like "admin/api/activity" keep a base path such as /omlx.
    var baseURL: URL { URL(string: serverBase + "/") ?? apiURL }
    /// The app runs on the same Mac as oMLX and always polls it directly: a public hostname may
    /// sit behind an SSO login, which answers the app's API calls with a redirect.
    /// The configurable URL is only for the browser (dashboard link and widget tap).
    let apiURL = URL(string: Monitor.defaultBase + "/")!

    /// Opens the dashboard already logged in: oMLX's /admin/auto-login sets the session cookie from the key.
    /// Built only when the popover or the widget's omlxbar://dashboard link asks for it: the key never goes
    /// into the snapshot, which any local process can read from the loopback feed.
    /// The key is percent-encoded by hand: URLComponents would re-encode its escapes, and a bare "+"
    /// would arrive as a space on the server.
    var dashboardLink: URL {
        let admin = baseURL.appending(path: "admin")
        guard let key = apiKey(), !key.isEmpty else { return admin }
        return URL(string: "admin/auto-login?key=\(Self.pathEncode(key))&redirect=/admin/dashboard",
                    relativeTo: baseURL) ?? admin
    }

    /// A fixed snapshot, no polling: for `--render`.
    init(preview: Snapshot) { snapshot = preview }

    init() {
        serverBase = UserDefaults.standard.string(forKey: Self.baseDefaultsKey) ?? Self.defaultBase
        savedKey = Self.keychain(Self.keyService)
        watch = CallerWatch()
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                // Faster while requests run, so a client that opens a connection per request is still seen.
                let busy = self.map { Date().timeIntervalSince($0.lastBusy) < 10 } ?? false
                try? await Task.sleep(for: .seconds(busy ? 1 : 2))
            }
        }
    }

    func refresh() { Task { lastUsageFetch = .distantPast; await poll() } }

    private func poll() async {
        var next = snapshot
        next.updatedAt = Date()
        do {
            next.activity = try await get("admin/api/activity", as: ActivityResponse.self).active_models
            next.reachable = true
            if Date().timeIntervalSince(lastUsageFetch) > 30 {
                // History can be switched off or briefly unavailable; the live view goes on without it.
                next.usage = try? await get("admin/api/usage?range=today", as: UsageResponse.self).totals
                lastUsageFetch = Date()
            }
        } catch {
            next.reachable = false
            next.activity = nil
        }
        await updateCallers(&next)
        if Date().timeIntervalSince(lastPowerFetch) > 10 {
            next.powerWatts = await power()
            lastPowerFetch = Date()
        }
        next.feedToken = WidgetFeed.token
        snapshot = next
        WidgetFeed.shared.publish(next)
    }

    private func updateCallers(_ next: inout Snapshot) async {
        next.callers = nil
        guard let watch else { return }
        if let model = next.model?.id {
            let active = next.requestsInHand
            if active > 0 { lastBusy = Date() }
            next.callers = await watch.poll(model: model, active: active)
            if let total = try? await get("admin/api/stats", as: StatsResponse.self).total_requests {
                watch.count(total: total, model: model)
            }
        }
        watch.save()
        next.recentRuns = watch.log.latest
    }

    func saveHistory() { watch?.save(now: true) }

    // MARK: Preferences

    /// Validates and stores the server base URL. Returns an error line for the form, nil when saved.
    func updateServerBase(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let u = URL(string: trimmed), let scheme = u.scheme, ["http", "https"].contains(scheme),
              u.host != nil else { return "Not a valid URL: include http:// or https://" }
        if trimmed != serverBase {
            serverBase = trimmed
            UserDefaults.standard.set(serverBase, forKey: Self.baseDefaultsKey)
        }
        return nil
    }

    /// Writes the key to the keychain through /usr/bin/security, like the HA token; empty deletes it.
    /// The command goes in on stdin (`security -i`), so the key never shows in the process list.
    /// Returns an error line for the form, nil when saved.
    func saveAPIKey(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != (savedKey ?? "") else { return nil }
        // security -i takes a double-quoted argument but no escapes inside it.
        if key.contains(where: { "\"\\\n\r".contains($0) }) { return "The key has a quote, backslash or line break: not saved" }
        let account = NSUserName().filter { $0 != "\"" && $0 != "\\" }
        let command = key.isEmpty
            ? "delete-generic-password -a \"\(account)\" -s \(Self.keyService)\n"
            : "add-generic-password -U -a \"\(account)\" -s \(Self.keyService) -w \"\(key)\"\n"
        let p = Process(), input = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["-i"]
        p.standardInput = input
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "Could not run /usr/bin/security" }
        input.fileHandleForWriting.write(Data(command.utf8))
        try? input.fileHandleForWriting.close()
        p.waitUntilExit()
        // Deleting a key that was never saved fails harmlessly; an add that fails is reported.
        if !key.isEmpty, Self.keychain(Self.keyService) != key { return "The keychain refused the key" }
        savedKey = key.isEmpty ? nil : key
        refresh()
        return nil
    }

    /// Saved key wins; else the key oMLX itself keeps in its settings, read on every call.
    private func apiKey() -> String? {
        if let savedKey, !savedKey.isEmpty { return savedKey }
        guard let data = FileManager.default.contents(atPath: settingsPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = json["auth"] as? [String: Any] else { return nil }
        return auth["api_key"] as? String
    }

    // MARK: Actions

    /// Force-unloads the model that matters, the way the widget's button does; aborts live requests if busy.
    /// The outcome shows as a notice in the popover.
    func forceUnload() {
        guard let id = snapshot.model?.id else { return }
        Task {
            // Built as a relative URL string so the percent-escapes survive parsing (appending(path:)
            // would encode the "%" again, turning %20 into %2520).
            var request = URLRequest(url: URL(string: "admin/api/models/\(Self.pathEncode(id))/unload",
                                                relativeTo: apiURL)!, timeoutInterval: 5)
            request.httpMethod = "POST"
            if let key = apiKey() { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            let code = ((try? await URLSession.shared.data(for: request))?.1 as? HTTPURLResponse)?.statusCode
            switch code {
            case 200: show("Unloaded \(id)")
            case 202: show("Unloading \(id) after its live requests are aborted")
            case 401, 403: show("Unload refused: the API key is missing or wrong")
            case 404: show("Unload failed: oMLX does not know \(id)")
            case 409: show("Unload refused: \(id) is still loading")
            case let c?: show("Unload failed: HTTP \(c)")
            case nil: show("Unload failed: oMLX did not answer")
            }
            refresh()
        }
    }

    private var noticeTask: Task<Void, Never>?

    func show(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    /// encodeURIComponent, so ids with slashes or spaces stay one path segment (the dashboard does the same).
    static func pathEncode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }

    // MARK: Home Assistant power

    private var lastPowerFetch = Date.distantPast
    private var haToken: String?

    /// nil when HA is not set up or unreachable, the token is missing, or the plug reports unavailable.
    private func power() async -> Double? {
        guard let ha = Config.shared.homeAssistant else { return nil }
        if haToken == nil { haToken = Self.keychain(ha.tokenService) }
        guard let token = haToken else { return nil }
        var request = URLRequest(url: ha.url.appending(path: "/api/states/\(ha.entity)"), timeoutInterval: 3)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let code = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if code == 401 { haToken = nil; return nil }  // token replaced: read it again next time
        struct State: Decodable { var state: String }
        return (try? JSONDecoder().decode(State.self, from: data)).flatMap { Double($0.state) }
    }

    /// Through /usr/bin/security, which items it created already trust, so no keychain prompt.
    static func keychain(_ service: String) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", service, "-w"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let value = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 && !value.isEmpty ? value : nil
    }

    private func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        var request = URLRequest(url: URL(string: path, relativeTo: apiURL)!, timeoutInterval: 3)
        if let key = apiKey() { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func restartServer() {
        guard let label = Config.shared.launchdLabel else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["kickstart", "-k", "gui/\(getuid())/\(label)"]
        try? p.run()
    }
}
