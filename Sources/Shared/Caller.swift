import Foundation

/// Who sent a request to oMLX. Labels only: never a command line, a key or any prompt text, because the
/// snapshot is readable by any local process and the history is kept on disk.
struct Caller: Codable, Hashable {
    /// Project folder, container, program or machine: the most specific one known.
    var name: String
    /// The script or program, when it says more than `name` does.
    var program: String?
    /// The agent it runs under: "Codex in T3", "Claude Code".
    var tool: String?
    /// The machine, or its address when it is not one we know.
    var host: String

    /// The machine is known but not what runs on it.
    var isHostOnly: Bool { name == host }

    /// "detector.py · Codex in T3 · laptop"
    var origin: String {
        [program, tool, isHostOnly ? nil : host].compactMap { $0 }.filter { $0 != name }.joined(separator: " · ")
    }
}

/// A stretch of requests from one caller to one model.
struct CallerRun: Codable, Hashable {
    var start: Date
    var end: Date
    var model: String
    var caller: Caller
    var requests: Int
}

/// The history. Pure, so the self-check can drive it.
struct CallerLog: Codable {
    var version = 1
    var runs: [CallerRun] = []

    /// Requests closer together than this belong to the same run.
    static let gap: TimeInterval = 180
    static let keep: TimeInterval = 30 * 86_400
    static let limit = 2000

    /// `caller` is using `model` now, and `requests` of its requests finished since the last call.
    mutating func record(_ caller: Caller, model: String, requests: Int = 0, at now: Date) {
        let open = runs.indices.reversed().prefix(20).filter {
            runs[$0].model == model && now.timeIntervalSince(runs[$0].end) < Self.gap
        }
        let sameHost = open.filter { runs[$0].caller.host == caller.host }
        // A lookup can miss a connection that closed quickly, or finish after the first sighting. Either way the
        // machine alone is the same run as the caller we do know on that machine.
        let match = open.first { runs[$0].caller == caller }
            ?? (caller.isHostOnly ? sameHost.first : sameHost.first { runs[$0].caller.isHostOnly })
        guard let i = match else {
            runs.append(CallerRun(start: now, end: now, model: model, caller: caller, requests: requests))
            return
        }
        if runs[i].caller.isHostOnly { runs[i].caller = caller }
        runs[i].end = now
        runs[i].requests += requests
    }

    mutating func prune(at now: Date) {
        runs.removeAll { now.timeIntervalSince($0.end) > Self.keep }
        if runs.count > Self.limit { runs.removeFirst(runs.count - Self.limit) }
    }

    /// Newest first.
    var latest: [CallerRun] { runs.sorted { $0.end > $1.end } }
}
