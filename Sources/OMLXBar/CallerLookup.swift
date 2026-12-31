import Foundation

/// Finds what owns the client end of a connection, by asking the machine it comes from.
enum CallerLookup {
    /// Machines we may ask. Anything else shows by address only: never SSH to an unknown client.
    enum Machine: Decodable {
        case mac(name: String, ssh: String)
        case docker(name: String, ssh: String)
        /// Known by name, not worth asking.
        case named(String)
        /// The reverse proxy: only the oMLX dashboard comes this way, since its hostname sits behind the login.
        case proxy

        var name: String {
            switch self {
            case .mac(let name, _), .docker(let name, _), .named(let name): name
            case .proxy: "proxy"
            }
        }

        private enum Key: String, CodingKey { case kind, name, ssh }
        private enum Kind: String, Decodable { case mac, docker, named, proxy }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func text(_ key: Key) throws -> String { try c.decode(String.self, forKey: key) }
            switch try c.decode(Kind.self, forKey: .kind) {
            case .mac: self = .mac(name: try text(.name), ssh: try text(.ssh))
            case .docker: self = .docker(name: try text(.name), ssh: try text(.ssh))
            case .named: self = .named(try text(.name))
            case .proxy: self = .proxy
            }
        }
    }

    static let machines = Config.shared.machines ?? [:]

    static func hostName(_ c: Connection) -> String {
        c.isLocal ? Config.shared.name ?? "this Mac" : machines[c.ip]?.name ?? c.ip
    }

    struct Found: Equatable {
        var caller: Caller
        /// This app's own polling.
        var isSelf = false
        /// A dashboard tab polling for stats.
        var isBrowser = false
        /// Open WebUI, which calls on behalf of whoever is signed in to it.
        var isOpenWebUI = false
    }

    /// nil when the machine did not answer or the connection had already closed.
    static func find(_ c: Connection) async -> Found? {
        let host = hostName(c), output: String?
        if c.isLocal {
            output = await Shell.run("/bin/sh", ["-c", macScript(c)], timeout: 5)
        } else {
            switch machines[c.ip] {
            case .mac(_, let ssh): output = await self.ssh(ssh, macScript(c))
            case .docker(_, let ssh): output = await self.ssh(ssh, linuxScript(c))
            case .named, .proxy, nil: return nil
            }
        }
        return output.flatMap { parse($0, port: c.port, host: host, ownPID: getpid()) }
    }

    /// One SSH connection per machine is kept for two minutes, so a lookup costs about 20 ms and can catch a
    /// client that opens a new connection for every request.
    static func ssh(_ target: String, _ script: String, timeout: TimeInterval = 6) async -> String? {
        await Shell.run("/usr/bin/ssh", [
            "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "-o", "ControlMaster=auto", "-o", "ControlPersist=120",
            "-o", "ControlPath=~/.ssh/ob-%C", target, "/bin/sh -c \(Shell.quote(script))",
        ], timeout: timeout)
    }

    // MARK: Scripts (read-only)

    /// The process holding the client port, its ancestors (P lines) and their working folders (C lines).
    private static func macScript(_ c: Connection) -> String {
        """
        p=$(/usr/sbin/lsof -nP -a -iTCP:\(c.port) -sTCP:ESTABLISHED -Fpn 2>/dev/null |
          /usr/bin/awk -v m=":\(c.port)->\(address(c.server)):" '/^p/{p=substr($0,2)} /^n/&&index($0,m){print p;exit}')
        [ -n "$p" ] || exit 0
        q=$p; ids=$p; n=0
        while [ -n "$q" ] && [ "$q" -gt 1 ] && [ $n -lt 10 ]; do
          up=$(/bin/ps -o ppid= -p $q | /usr/bin/tr -d ' ')
          printf 'P\\t%s\\t%s\\t%s\\n' "$q" "$(/bin/ps -o comm= -p $q)" \
            "$(/bin/ps -ww -o args= -p $q | /usr/bin/head -1 | /usr/bin/cut -c1-400)"
          ids="$ids,$q"; q=$up; n=$((n+1))
        done
        /usr/sbin/lsof -a -d cwd -p $ids -Fpn 2>/dev/null |
          /usr/bin/awk '/^p/{p=substr($0,2)} /^n/{printf "C\\t%s\\t%s\\n",p,substr($0,2)}'
        """
    }

    /// Containers with a connection to oMLX (D lines: port, container), then the host's own processes (H lines).
    /// Containers on the host network share its connections, so those show up as host processes instead.
    private static func linuxScript(_ c: Connection) -> String {
        """
        f="state established dst \(address(c.server)) dport = :\(Monitor.serverPort)"
        docker inspect -f '{{.State.Pid}} {{.HostConfig.NetworkMode}} {{.Name}}' $(docker ps -q) 2>/dev/null |
        while read -r pid net name; do
          [ "$net" = host ] && continue
          for l in $(nsenter -t "$pid" -n ss -Htn $f 2>/dev/null | awk '{print $3}'); do
            printf 'D\\t%s\\t%s\\n' "${l##*:}" "${name#/}"
          done
        done
        ss -Htnp $f 2>/dev/null | awk '{print $3, $5}' | while read -r l users; do
          pid=$(printf %s "$users" | sed -n 's/.*pid=\\([0-9]*\\).*/\\1/p'); [ -n "$pid" ] || continue
          printf 'H\\t%s\\t%s\\t%s\\n' "${l##*:}" "$(cat /proc/$pid/comm)" "$(readlink /proc/$pid/cwd)"
        done
        """
    }

    /// Only an address may reach a script.
    private static func address(_ s: String) -> String { s.filter { $0.isNumber || $0 == "." } }

    // MARK: Reading the answer

    private struct Proc { var pid: Int32; var path: String; var args: String; var cwd = "" }

    static func parse(_ output: String, port: Int, host: String, ownPID: Int32) -> Found? {
        var chain: [Proc] = [], containers: [(port: Int, name: String)] = [], hostProcs: [(port: Int, name: String, cwd: String)] = []
        for line in output.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            switch f.first {
            case "P" where f.count >= 4: chain.append(Proc(pid: Int32(f[1]) ?? 0, path: f[2], args: f[3]))
            case "C" where f.count >= 3:
                if let i = chain.firstIndex(where: { "\($0.pid)" == f[1] }) { chain[i].cwd = f[2] }
            case "D" where f.count >= 3: containers.append((Int(f[1]) ?? 0, f[2]))
            case "H" where f.count >= 4: hostProcs.append((Int(f[1]) ?? 0, f[2], f[3]))
            default: break
            }
        }
        if let p = hostProcs.first(where: { $0.port == port }) {
            return Found(caller: Caller(name: project(p.cwd) ?? p.name, program: p.name, host: host))
        }
        // Docker usually keeps the source port through NAT. When it did not, one candidate is still an answer.
        if let name = containers.first(where: { $0.port == port })?.name
            ?? (Set(containers.map(\.name)).count == 1 ? containers.first?.name : nil) {
            return Found(caller: Caller(name: name, host: host), isOpenWebUI: name == OpenWebUI.container)
        }
        guard let first = chain.first else { return nil }
        let tool = tool(chain)
        var program: String? = program(first)
        // The agent itself is calling: "Codex" says it, "codex" or "omnigent.runner" beside it adds nothing.
        if let t = tool?.lowercased(), let p = program?.lowercased(),
           t.hasPrefix(p) || p.hasPrefix(t.prefix { $0.isLetter }) { program = nil }
        let name = chain.lazy.compactMap { project($0.cwd) }.first ?? program ?? tool ?? host
        return Found(caller: Caller(name: name, program: program, tool: tool, host: host),
                     isSelf: first.pid == ownPID, isBrowser: browsers.contains { first.path.contains($0) })
    }

    private static let browsers = ["Google Chrome", "Safari", "WebKit.Networking", "firefox", "Microsoft Edge",
                                   "Brave Browser", "Arc.app", "ChatGPT Atlas"]

    /// `~/code/aside/src` is "aside"; a T3 worktree is the repo it belongs to; home and system folders are nothing.
    static func project(_ cwd: String) -> String? {
        let parts = cwd.split(separator: "/").map(String.init)
        guard parts.count > 2, parts[0] == "Users" || parts[0] == "home" else {
            return parts.count > 1 && parts[0] == "root" ? parts.last : nil
        }
        let inHome = Array(parts.dropFirst(2))
        if inHome[0] == "code" { return inHome.count > 1 ? inHome[1] : nil }
        if inHome.count > 2, inHome[0] == ".t3", inHome[1] == "worktrees" { return inHome[2] }
        // Tool state such as ~/.codex or ~/Library says where the tool lives, not what it is working on.
        if inHome[0].hasPrefix(".") || (inHome[0] == "Library" && !cwd.contains("/CloudStorage/")) { return nil }
        return inHome.last
    }

    private static let interpreters = ["python", "node", "ruby", "perl", "bash", "zsh", "sh", "uv", "bun", "deno"]

    /// The script for an interpreter, else the executable. Arguments after it are dropped: they can hold secrets.
    private static func program(_ p: Proc) -> String {
        let exe = p.path.split(separator: "/").last.map(String.init) ?? p.path
        let base = exe.lowercased().prefix { $0.isLetter }
        guard interpreters.contains(String(base)) else { return exe }
        // The executable path can contain spaces, so cut it off whole before splitting the rest.
        let rest = p.args.hasPrefix(p.path) ? p.args.dropFirst(p.path.count) : p.args.drop { $0 != " " }
        var words = rest.split(separator: " ").map(String.init)[...]
        while let word = words.popFirst() {
            if word == "-m" { return words.first ?? exe }
            if word == "-c" || word == "-e" || word == "-" { return exe }
            if !word.hasPrefix("-") { return word.split(separator: "/").last.map(String.init) ?? exe }
        }
        return exe
    }

    /// The nearest agent above the caller, and whether T3 Code runs it.
    private static func tool(_ chain: [Proc]) -> String? {
        var agent: String?, inT3 = false
        for p in chain {
            let exe = p.path.split(separator: "/").last.map { $0.lowercased() } ?? ""
            if exe == "t3" { inT3 = true }
            guard agent == nil else { continue }
            if exe == "codex" || exe.hasPrefix("codex-") { agent = "Codex" }
            else if exe == "claude" || p.path.contains("/claude/versions/") || p.args.contains("claude-agent-sdk") { agent = "Claude Code" }
            else if p.path.contains("/omnigent/") || p.args.contains("omnigent") { agent = "Omnigent" }
            else if exe == "gemini" || exe == "agy" || p.path.contains("Antigravity") { agent = "Antigravity" }
        }
        return inT3 ? (agent.map { "\($0) in T3" } ?? "T3 Code") : agent
    }
}

/// Runs a program off the main thread and returns what it printed, or nil if it failed or ran too long.
enum Shell {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = arguments
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return done.resume(returning: nil) }
                let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                kill.cancel()
                done.resume(returning: p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
        }
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
}
