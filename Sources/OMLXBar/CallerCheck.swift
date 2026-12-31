import Foundation

/// The caller half of `--self-check`, on output recorded from real machines, with the names changed.
enum CallerCheck {
    static func run() {
        connections()
        queue()
        counting()
        lookups()
        openWebUI()
        history()
        views()
        config()
    }

    private static func config() {
        let json = """
            {"machines": {"192.168.1.20": {"kind": "mac", "name": "laptop", "ssh": "laptop"}, "192.168.1.50": {"kind": "proxy"}}}
            """
        let c = try! JSONDecoder().decode(Config.self, from: Data(json.utf8))
        guard case .mac("laptop", "laptop")? = c.machines?["192.168.1.20"], case .proxy? = c.machines?["192.168.1.50"] else {
            preconditionFailure("machines from the config")
        }
        precondition((try? Config.load(URL(fileURLWithPath: "/nonexistent")))?.machines == nil, "no config is fine")
        precondition((try? JSONDecoder().decode(Config.self, from: Data(#"{"machines":{"a":{"kind":"mac"}}}"#.utf8))) == nil, "a machine needs its fields")
    }

    private static func connections() {
        let sample = ConnectionTracker.parse("""
            ,bytes_in,bytes_out,
            tcp4 *:8000<->*:*,,,
            tcp4 127.0.0.1:8000<->127.0.0.1:55471,12490686,24976661,
            tcp4 192.168.1.10:8000<->192.168.1.20:55482,1834,0,
            tcp4 192.168.1.10:52000<->192.168.1.13:8123,10,20,
            """, port: 8000)
        precondition(sample.count == 2, "clients of our port only, not the listener or outgoing connections")
        let aside = Connection(server: "192.168.1.10", ip: "192.168.1.20", port: 55482)
        precondition(sample[aside]?.in == 1834 && !aside.isLocal, "remote client")
        precondition(Connection(server: "192.168.1.10", ip: "192.168.1.10", port: 1).isLocal, "this Mac dialling its own address")

        // An idle keep-alive client against one waiting for its whole reply: the waiting one owns the request.
        let idle = Connection(server: "s", ip: "a", port: 9), waiting = Connection(server: "s", ip: "b", port: 2)
        let opened = Connection(server: "s", ip: "c", port: 3)
        let t0 = Date(timeIntervalSince1970: 0)
        var t = ConnectionTracker()
        t.update([idle: (500, 900), waiting: (700, 0), opened: (0, 0)], at: t0)
        precondition(t.busy(1) { _ in true } == [waiting], "nothing sent back yet means busy")
        precondition(t.busy(5) { _ in true }.count == 2, "a connection that has sent nothing is no caller")
        precondition(t.busy(1) { $0 != waiting } == [idle], "exclusions")
        // A stream keeps the request while another client makes a quick call.
        var u = ConnectionTracker()
        u.update([idle: (500, 100), waiting: (10, 10)], at: t0)
        u.update([idle: (500, 200), waiting: (10, 10)], at: t0 + 1)
        u.update([idle: (500, 300), waiting: (90, 40)], at: t0 + 2)
        precondition(u.busy(1) { _ in true } == [idle], "a running stream wins over a quick call")
        u.update([idle: (500, 300), waiting: (900, 40)], at: t0 + 3)
        precondition(u.busy(1) { _ in true } == [waiting], "a finished stream gives way to the next request")
    }

    private static func queue() {
        let running = Connection(server: "s", ip: "a", port: 1), queued = Connection(server: "s", ip: "b", port: 2)
        var t = ConnectionTracker()
        t.update([running: (10, 0)], at: Date(timeIntervalSince1970: 0))
        t.update([running: (10, 0), queued: (10, 0)], at: Date(timeIntervalSince1970: 1))
        precondition(t.busy(2) { _ in true } == [running, queued], "the request being served comes before the queue")
    }

    private static func counting() {
        let a = Caller(name: "a", host: "a"), b = Caller(name: "b", host: "b")
        func r(_ caller: Caller, _ sent: Double) -> RequestQueue.Request {
            .init(id: .init(connection: Connection(server: "s", ip: caller.host, port: 1), sent: Date(timeIntervalSince1970: sent)), caller: caller)
        }
        // a, b and a again: each finish shows once the next request is already being served.
        var q = RequestQueue()
        q.look([r(a, 0), r(b, 1)])
        precondition(q.finished(0).isEmpty)
        q.look([r(b, 1), r(a, 2)])
        precondition(q.finished(1).map(\.caller) == [a], "a finished request belongs to whoever was being served, not to the next one")
        q.look([r(a, 2)])
        precondition(q.finished(1).map(\.caller) == [b])
        q.look([])
        precondition(q.finished(1).map(\.caller) == [a])
        q.look([])
        precondition(q.finished(1).isEmpty, "a request nobody saw is not credited here")
        // The total goes up just after the look, while the finished request still shows as in hand.
        q = RequestQueue()
        q.look([r(a, 0), r(b, 1)])
        precondition(q.finished(1).map(\.caller) == [a])
        q.look([r(a, 0), r(b, 1)])
        precondition(q.finished(1).map(\.caller) == [b], "a request is counted once")
        // Two finished between looks.
        q = RequestQueue()
        q.look([r(a, 0), r(b, 1)])
        _ = q.finished(0)
        q.look([])
        precondition(q.finished(2).map(\.caller) == [a, b])
    }

    private static func lookups() {
        let python = "/opt/homebrew/Cellar/python@3.15/3.15.3/Frameworks/Python.framework/Versions/3.15/Resources/Python.app/Contents/MacOS/Python"
        let aside = find("""
            P\t38558\t\(python)\t\(python) detector.py .private/v2/
            P\t95185\tcodex\tcodex app-server -c thread_unload_delay_secs=0
            P\t2064\t/Users/me/.t3/runtime/versions/0.1.16/t3\t/Users/me/.t3/runtime/versions/0.1.16/t3 serve
            C\t38558\t/Users/me/code/aside
            C\t95185\t/Users/me/code
            """, "laptop")
        precondition(aside?.caller == Caller(name: "aside", program: "detector.py", tool: "Codex in T3", host: "laptop"), "Aside")
        precondition(aside?.caller.origin == "detector.py · Codex in T3 · laptop", "origin line")

        let omnigent = find("""
            P\t10\t/Users/me/.local/share/uv/tools/omnigent/bin/python\t/Users/me/.local/share/uv/tools/omnigent/bin/python -P -m omnigent.runner._zygote
            C\t10\t/Users/me
            """, "laptop")
        precondition(omnigent?.caller == Caller(name: "Omnigent", tool: "Omnigent", host: "laptop"), "Omnigent")
        precondition(omnigent?.caller.origin == "laptop", "a name is not repeated")

        let secret = find("P\t10\t/bin/zsh\t/bin/zsh -c curl -H 'Authorization: Bearer abc'\nC\t10\t/", "laptop")
        precondition(secret?.caller == Caller(name: "zsh", program: "zsh", host: "laptop"), "arguments never reach a label")

        let bar = "/Applications/oMLX Bar.app/Contents/MacOS/OMLXBar"
        precondition(find("P\t42\t\(bar)\t\(bar)\nC\t42\t/", "Mac Studio")?.isSelf == true, "own polling")
        let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        precondition(find("P\t7\t\(chrome)\t\(chrome)", "Mac Studio")?.isBrowser == true, "dashboard tab")

        precondition(find("D\t33584\topen-webui\nD\t9\tother", "docker-host", port: 33584)?.caller
                     == Caller(name: "open-webui", host: "docker-host"), "container by port")
        precondition(find("D\t1\topen-webui\nD\t2\tother", "docker-host", port: 1)?.isOpenWebUI == true
                     && find("D\t1\topen-webui\nD\t2\tother", "docker-host", port: 2)?.isOpenWebUI == false, "only Open WebUI has users to ask about")
        precondition(find("D\t1\topen-webui\nD\t2\topen-webui", "docker-host", port: 9)?.caller.name == "open-webui", "one container, port changed by NAT")
        precondition(find("D\t1\ta\nD\t2\tb", "docker-host", port: 9) == nil, "two containers and no port match is no answer")
        precondition(find("H\t5\tpython3\t/root/jobs", "docker-host")?.caller == Caller(name: "jobs", program: "python3", host: "docker-host"), "host process")
        precondition(find("", "laptop") == nil, "closed connection")

        let folders = ["/Users/me/code/aside/src": "aside", "/Users/me/.t3/worktrees/my-gateway/t3-1": "my-gateway",
                       "/Users/me/Library/CloudStorage/OneDrive-Work": "OneDrive-Work", "/Users/me/code": nil,
                       "/Users/me": nil, "/": nil, "/Users/me/.codex/sessions": nil, "/Users/me/Library/Caches/x": nil]
        for (path, name) in folders { precondition(CallerLookup.project(path) == name, "project of \(path)") }
        precondition(Shell.quote("a'b") == #"'a'\''b'"#, "shell quoting")
    }

    private static func find(_ s: String, _ host: String, port: Int = 5) -> CallerLookup.Found? {
        CallerLookup.parse(s, port: port, host: host, ownPID: 42)
    }

    private static func openWebUI() {
        func r(_ id: String, _ user: String, done: Bool = false, age: Int, quiet: Int = 0, model: String = "m") -> OpenWebUI.Reply {
            .init(id: id, user: user, model: model, isDone: done, age: age, quiet: quiet)
        }
        func user(_ replies: [OpenWebUI.Reply], claimed: Set<String> = []) -> String? {
            OpenWebUI.reply(in: replies, model: "m", claimed: claimed)?.user
        }
        let alice = r("1", "Alice", age: 30), bob = r("2", "Bob", age: 1)
        precondition(user([alice, bob]) == "Bob", "a new request belongs to the newest unfinished reply")
        precondition(user([alice, bob], claimed: ["2"]) == "Alice", "two people at once are both named")
        precondition(user([alice], claimed: ["1"]) == "Alice", "one reply can take several requests")
        precondition(user([r("1", "Alice", done: true, age: 60, quiet: 3)]) == "Alice", "title and tags after the reply")
        precondition(user([r("1", "Alice", done: true, age: 90, quiet: 40)]) == nil, "an old reply does not name a temporary chat")
        precondition(user([r("1", "Alice", age: 300, quiet: 300)]) == nil, "a reply that broke off is not running")
        precondition(user([r("1", "Alice", age: 300, quiet: 2)]) == "Alice", "a long reply that is using tools")
        precondition(user([r("1", "Alice", age: 1, model: "gpt")]) == nil, "another provider's model is not ours")
        precondition(user([r("1", "Alice", age: 1, model: "local.m")]) == "Alice", "model prefix")
    }

    private static func history() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let aside = Caller(name: "aside", tool: "Codex in T3", host: "laptop"), laptop = Caller(name: "laptop", host: "laptop")
        let webui = Caller(name: "open-webui", host: "docker-host")
        var log = CallerLog()
        log.record(laptop, model: "m", at: t0)
        log.record(aside, model: "m", at: t0 + 1)
        precondition(log.runs.count == 1 && log.runs[0].caller == aside && log.runs[0].start == t0, "a traced caller names the run")
        log.record(webui, model: "m", requests: 1, at: t0 + 2)
        log.record(laptop, model: "m", requests: 2, at: t0 + 3)
        precondition(log.runs.count == 2 && log.runs[0].requests == 2, "two callers at once keep their own runs")
        log.record(aside, model: "other", at: t0 + 4)
        log.record(aside, model: "m", at: t0 + 600)
        precondition(log.runs.count == 4, "another model or a long gap starts a new run")
        precondition(log.latest.first?.start == t0 + 600, "newest first")
        log.prune(at: t0 + CallerLog.keep + 60)
        precondition(log.runs.count == 1, "old runs go")
    }

    /// Saves and reloads a history, then checks an unreadable file is kept aside and reported.
    @MainActor static func disk() {
        let dir = FileManager.default.temporaryDirectory.appending(path: "omlx-bar-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "callers.json")
        let first = CallerWatch(file: file)
        first.count(total: 5, model: "m")
        first.count(total: 7, model: "m")
        first.save(now: true)
        let second = CallerWatch(file: file)
        precondition(second.historyError == nil && second.log.runs.first?.requests == 2, "history survives a restart")
        try! Data("{".utf8).write(to: file)
        let third = CallerWatch(file: file)
        precondition(third.historyError != nil && third.log.runs.isEmpty, "an unreadable history is reported")
        precondition(FileManager.default.fileExists(atPath: dir.appending(path: "callers.unreadable.json").path), "and kept")
        let blocked = CallerWatch(file: URL(fileURLWithPath: "/dev/null/callers.json"))
        blocked.count(total: 1, model: "m"); blocked.count(total: 2, model: "m"); blocked.save(now: true)
        precondition(blocked.historyError != nil, "a failed save is reported")
    }

    private static func views() {
        var s = SelfCheck.snap(SelfCheck.generating)
        s.callers = [Caller(name: "aside", program: "detector.py", tool: "Codex in T3", host: "laptop"), Caller(name: "open-webui", host: "docker-host")]
        precondition(s.menuBarText == "aside · 72 tok/s", "menu bar names the caller")
        precondition(s.callerText == "aside · detector.py · Codex in T3 · laptop · +1", "widget line")
        var l = SelfCheck.snap(#"{"active_models":{"models":[{"id":"m","is_loading":true}],"total_active_requests":0}}"#)
        l.callers = s.callers
        precondition(l.requestsInHand == 1 && l.menuBarText == "aside · Loading", "whoever woke the model is named while it loads")
        precondition(SelfCheck.snap(SelfCheck.loaded).requestsInHand == 0, "a loaded, idle model has no caller")
        precondition(Format.short("a-long-project-name") == "a-long-projec…", "long names are cut in the menu bar")
    }

    /// A popover's worth of history for `--render`.
    static func sampleRuns(_ now: Date) -> [CallerRun] {
        let swift = "Swift-Inkling-2-Mini-oQ4e", aside = Caller(name: "aside", program: "detector.py", tool: "Codex in T3", host: "laptop")
        return [CallerRun(start: now - 900, end: now - 5, model: swift, caller: aside, requests: 206),
                CallerRun(start: now - 2000, end: now - 1900, model: swift, caller: Caller(name: "Bob", program: "open-webui", host: "docker-host"), requests: 4),
                CallerRun(start: now - 90_000, end: now - 88_000, model: "Qwen4-35B-A3B-oQ3e-mtp",
                          caller: Caller(name: "wall-dashboard", tool: "Claude Code in T3", host: "Mac Studio"), requests: 48),
                CallerRun(start: now - 95_000, end: now - 94_000, model: swift, caller: Caller(name: "192.168.1.77", host: "192.168.1.77"), requests: 3),
                CallerRun(start: now - 99_000, end: now - 98_000, model: swift, caller: aside, requests: 12)]
    }
}
