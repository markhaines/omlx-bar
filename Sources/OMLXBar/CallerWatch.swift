import Foundation

/// Names the callers of the requests in flight and keeps the history.
@MainActor
final class CallerWatch {
    private(set) var log = CallerLog()
    /// Why the history is not being kept, for the popover. nil while it is.
    private(set) var historyError: String?

    private var tracker = ConnectionTracker()
    private var found: [Connection: CallerLookup.Found] = [:]
    private var asking: Set<Connection> = []
    /// The Open WebUI reply each request is for. Per request, because Open WebUI shares its connections between
    /// users. nil inside means it was asked and could not say.
    private var replies: [RequestQueue.Request.ID: OpenWebUI.Reply?] = [:]
    /// The last caller traced on each address, for a connection that closes before its lookup answers.
    private var lastTraced: [String: (caller: Caller, at: Date)] = [:]
    /// Machines that did not answer, so a sleeping Mac is not asked on every poll.
    private var silentUntil: [String: Date] = [:]
    private var serverPID: String?
    private var queue = RequestQueue()
    /// Whoever was last seen using it, for a request too quick to be seen in the queue.
    private var lastSeen: (caller: Caller, at: Date)?
    private var lastTotal: Int?
    private var savedRuns: [CallerRun] = []
    private var lastSave = Date.distantPast

    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "oMLX Bar/callers.json")) {
        self.file = file
        load()
    }

    /// One look at the connections. `active` is how many requests oMLX is running or queueing for `model`.
    func poll(model: String, active: Int) async -> [Caller] {
        var requests: [RequestQueue.Request] = []
        // A request can finish before the next look, so ask about the last look's newly traced ones first.
        await findUsers(of: queue.inHand, model: model)
        queue.rename(traced)
        defer {
            queue.look(requests)
            replies = replies.filter { known in requests.contains { $0.id == known.key } }
        }
        guard let sample = await sample() else { return [] }
        let now = Date()
        tracker.update(sample, at: now)
        found = found.filter { sample[$0.key] != nil }
        for c in sample.keys where c.isLocal { look(up: c) }  // cheap, and finds this app's own connection
        guard active > 0 else { return [] }

        var busy = tracker.busy(active) { c in
            if case .proxy = CallerLookup.machines[c.ip] { return false }
            return found[c].map { !$0.isSelf && !$0.isBrowser } ?? true
        }
        busy.forEach(look(up:))
        await findUsers(of: busy.map(id), model: model)
        var callers: [Caller] = []
        if busy.isEmpty {
            // Nothing but dashboard tabs: someone is using the chat or a benchmark in one.
            busy = tracker.busy(1) { found[$0]?.isSelf != true }
            requests = busy.map { .init(id: id($0), caller: Caller(name: "oMLX dashboard", host: "browser"), model: model) }
        } else {
            requests = busy.map { .init(id: id($0), caller: name($0, at: now), model: model) }
        }
        for r in requests where !callers.contains(r.caller) { callers.append(r.caller) }
        for caller in callers { log.record(caller, model: model, at: now) }
        if let first = callers.first { lastSeen = (first, now) }
        return callers
    }

    private func id(_ c: Connection) -> RequestQueue.Request.ID {
        .init(connection: c, sent: tracker.traffic[c]?.lastRequest ?? .distantPast)
    }

    /// Who a request was traced to: the person when it came from Open WebUI and it could say.
    private func traced(_ id: RequestQueue.Request.ID) -> Caller? {
        guard let f = found[id.connection] else { return nil }
        guard let reply = replies[id] ?? nil else { return f.caller }
        return Caller(name: reply.user, program: f.caller.name, host: f.caller.host)
    }

    /// Asks Open WebUI about the requests it has not been asked about. One quick question for all of them.
    private func findUsers(of ids: [RequestQueue.Request.ID], model: String) async {
        let new = ids.filter { found[$0.connection]?.isOpenWebUI == true && replies[$0] == nil }
        guard let first = new.first?.connection, silentUntil[OpenWebUI.container].map({ $0 < Date() }) ?? true else { return }
        let latest = await OpenWebUI.replies(on: first)
        if latest == nil { silentUntil[OpenWebUI.container] = Date().addingTimeInterval(60) }
        for id in new {
            let claimed = Set(replies.filter { $0.key != id && ids.contains($0.key) }.compactMap { $0.value?.id })
            replies.updateValue(OpenWebUI.reply(in: latest ?? [], model: model, claimed: claimed), forKey: id)
        }
    }

    /// oMLX's running total of finished requests. Any the queue cannot place go to whoever was last seen using it.
    func count(total: Int, model: String) {
        defer { lastTotal = total }
        guard let last = lastTotal, total > last else { return }  // first look, nothing new, or a server restart
        let now = Date()
        let placed = queue.finished(total - last)
        for r in placed { log.record(r.caller, model: r.model, requests: 1, at: now) }
        let rest = total - last - placed.count
        guard rest > 0 else { return }
        if let lastSeen, now.timeIntervalSince(lastSeen.at) < 15 {
            log.record(lastSeen.caller, model: model, requests: rest, at: now)
        } else {
            let unseen = "Too quick to trace"
            log.record(Caller(name: unseen, host: unseen), model: model, requests: rest, at: now)
        }
    }

    private func name(_ c: Connection, at now: Date) -> Caller {
        if let caller = traced(id(c)) { return caller }
        if let last = lastTraced[c.ip], now.timeIntervalSince(last.at) < 60 { return last.caller }
        let host = CallerLookup.hostName(c)
        return Caller(name: host, host: host)
    }

    private func look(up c: Connection) {
        guard found[c] == nil, !asking.contains(c), silentUntil[c.ip].map({ $0 < Date() }) ?? true else { return }
        asking.insert(c)
        Task {
            let started = Date()
            let answer = await CallerLookup.find(c)
            asking.remove(c)
            if let answer {
                found[c] = answer
                if !answer.isSelf, !answer.isBrowser, !answer.isOpenWebUI { lastTraced[c.ip] = (answer.caller, Date()) }
            } else if Date().timeIntervalSince(started) > 2.5 {
                silentUntil[c.ip] = Date().addingTimeInterval(60)
            }
        }
    }

    private func sample() async -> [Connection: (in: Int, out: Int)]? {
        if serverPID == nil {
            serverPID = await Shell.run("/usr/sbin/lsof", ["-nP", "-t", "-iTCP:\(Monitor.serverPort)", "-sTCP:LISTEN"], timeout: 3)?
                .split(separator: "\n").first.map(String.init)
        }
        guard let pid = serverPID,
              let text = await Shell.run("/usr/bin/nettop", ["-m", "tcp", "-p", pid, "-L", "1", "-x", "-n",
                                                             "-J", "bytes_in,bytes_out"], timeout: 3) else {
            serverPID = nil
            return nil
        }
        // The listening socket is always there, so no mention of the port means the server has a new process.
        if !text.contains(":\(Monitor.serverPort)<->") { serverPID = nil }
        return ConnectionTracker.parse(text, port: Monitor.serverPort)
    }

    // MARK: History on disk

    private func load() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            log = try decoder.decode(CallerLog.self, from: Data(contentsOf: file))
            savedRuns = log.runs
        } catch {
            // Keep the unreadable file for a look, and start again.
            let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            historyError = "The saved history could not be read; kept as \(aside.lastPathComponent)"
        }
    }

    /// At most every 10 s while requests run; `now` forces it (quit).
    func save(now force: Bool = false) {
        guard log.runs != savedRuns, force || Date().timeIntervalSince(lastSave) > 10 else { return }
        lastSave = Date()
        log.prune(at: lastSave)
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(log).write(to: file, options: .atomic)
            savedRuns = log.runs
            historyError = nil
        } catch {
            historyError = "History not saved: \(error.localizedDescription)"
        }
    }
}
