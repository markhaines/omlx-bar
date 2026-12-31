import Foundation
import SwiftUI

// MARK: - oMLX admin API payloads (only the fields we show)

struct ActivityResponse: Codable {
    var active_models: ActiveModels
}

struct ActiveModels: Codable {
    var models: [ActiveModel]
    var memory_pressure: MemoryPressure?
    var total_active_requests: Int?
    var total_waiting_requests: Int?
}

struct MemoryPressure: Codable {
    var current_bytes: Double
    var hard_bytes: Double
    var pressure_level: String?
}

struct ActiveModel: Codable {
    var id: String
    var is_loading: Bool?
    var loading_elapsed_seconds: Double?
    var loading_estimated_seconds: Double?
    var actual_size: Double?
    var estimated_size: Double?
    var active_requests: Int?
    var waiting_requests: Int?
    var prefilling: [Prefill]?
    var generating: [Generation]?
    var idle_seconds: Double?
    var ttl_remaining_seconds: Double?
}

struct Prefill: Codable {
    var processed: Double?
    var total: Double?
    var speed: Double?
}

struct Generation: Codable {
    var tokens_per_second: Double?
    var generated_tokens: Double?
}

struct StatsResponse: Codable {
    var total_requests: Int?
}

struct UsageResponse: Codable {
    var totals: UsageTotals
}

struct UsageTotals: Codable {
    var requests: Int
    var total_tokens: Double
    var generation_tps: Double?
    var prefill_tps: Double?
    var cache_efficiency: Double?
}

// MARK: - What the views show

enum ServerState: Equatable {
    case offline, idle, loading, ready, prefilling, generating

    var title: String {
        switch self {
        case .offline: "Offline"
        case .idle: "Idle"
        case .loading: "Loading"
        case .ready: "Ready"
        case .prefilling: "Reading prompt"
        case .generating: "Generating"
        }
    }

    var color: Color {
        switch self {
        case .offline: Palette.failed
        case .idle: .secondary
        case .loading: Palette.amber
        case .ready: Palette.ready
        case .prefilling: Palette.blue
        case .generating: Palette.ready
        }
    }
}

enum Palette {
    static let ready = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let amber = Color(red: 0.98, green: 0.70, blue: 0.16)
    static let blue = Color(red: 0.30, green: 0.62, blue: 1.0)
    static let failed = Color(red: 1.0, green: 0.35, blue: 0.32)
    static let memory = Color(red: 0.72, green: 0.52, blue: 1.0)
}

struct Snapshot: Codable {
    var reachable = false
    var activity: ActiveModels?
    var usage: UsageTotals?
    /// Wall power of this Mac from a Home Assistant smart plug, watts.
    var powerWatts: Double?
    /// Who the requests in flight came from, likeliest first.
    var callers: [Caller]?
    /// Newest first. Only for the popover: the app leaves it out of the widget's feed.
    var recentRuns: [CallerRun]?
    /// Set by the widget when the menu bar app does not answer.
    var appMissing = false
    /// Per-launch token the widget's unload button must send back. Never the API key: the snapshot is
    /// readable by any local process from the loopback feed.
    var feedToken: String?
    var updatedAt = Date()

    /// The model that matters: one working, else one loading, else the first loaded.
    var model: ActiveModel? {
        let models = activity?.models ?? []
        return models.first { !($0.generating ?? []).isEmpty || !($0.prefilling ?? []).isEmpty }
            ?? models.first { $0.is_loading == true }
            ?? models.first
    }

    /// What the widget gallery shows.
    static var preview: Snapshot {
        var s = Snapshot()
        s.reachable = true
        s.powerWatts = 96
        s.activity = ActiveModels(
            models: [ActiveModel(id: "Qwen4-35B-A3B-oQ3e-mtp", active_requests: 1,
                                 generating: [Generation(tokens_per_second: 72)])],
            memory_pressure: MemoryPressure(current_bytes: 17e9, hard_bytes: 27e9), total_active_requests: 1)
        s.usage = UsageTotals(requests: 17, total_tokens: 729_745, generation_tps: 72.5, prefill_tps: 621)
        return s
    }

    var state: ServerState {
        guard reachable else { return .offline }
        guard let m = model else { return .idle }
        if !(m.generating ?? []).isEmpty { return .generating }
        if !(m.prefilling ?? []).isEmpty { return .prefilling }
        if m.is_loading == true { return .loading }
        return .ready
    }

    /// Live decode speed summed over requests in flight.
    var tokensPerSecond: Double {
        (activity?.models ?? []).flatMap { $0.generating ?? [] }.compactMap(\.tokens_per_second).reduce(0, +)
    }

    var prefillSpeed: Double {
        (activity?.models ?? []).flatMap { $0.prefilling ?? [] }.compactMap(\.speed).reduce(0, +)
    }

    var activeRequests: Int { activity?.total_active_requests ?? 0 }
    var waitingRequests: Int { activity?.total_waiting_requests ?? 0 }

    /// Running, queued, or waiting for the model to load: oMLX counts no request until the model is in.
    var requestsInHand: Int {
        let loading = (activity?.models ?? []).contains { $0.is_loading == true }
        return max(activeRequests + waitingRequests, loading ? 1 : 0)
    }

    /// 0...1 for the dial: prompt read, load progress, memory in use when idle.
    var dialProgress: Double {
        switch state {
        case .prefilling:
            guard let p = model?.prefilling?.first, let done = p.processed, let total = p.total, total > 0 else { return 0 }
            return done / total
        case .loading:
            guard let e = model?.loading_elapsed_seconds, let est = model?.loading_estimated_seconds, est > 0 else { return 0.15 }
            return min(0.97, e / est)
        default:
            return memoryFraction
        }
    }

    var memoryFraction: Double {
        guard let p = activity?.memory_pressure, p.hard_bytes > 0 else { return 0 }
        return min(1, p.current_bytes / p.hard_bytes)
    }

    var memoryText: String {
        guard let p = activity?.memory_pressure else { return "–" }
        return "\(Format.gb(p.current_bytes)) / \(Format.gb(p.hard_bytes))"
    }

    var modelName: String { model.map { Format.modelName($0.id) } ?? "No model loaded" }

    /// The line under the model name.
    var detail: String {
        switch state {
        case .offline: return appMissing ? "Open oMLX Bar" : "Server not answering on :8000"
        case .idle: return "Loads on request"
        case .loading:
            let size = model?.estimated_size.map { Format.gb($0) } ?? ""
            return size.isEmpty ? "Loading weights" : "Loading \(size)"
        case .prefilling:
            guard let p = model?.prefilling?.first, let done = p.processed, let total = p.total else { return "Reading prompt" }
            return "\(Format.count(done)) / \(Format.count(total)) tokens"
        case .generating:
            let queued = waitingRequests > 0 ? " · \(waitingRequests) queued" : ""
            return "\(activeRequests) request\(activeRequests == 1 ? "" : "s")\(queued)"
        case .ready:
            if let ttl = model?.ttl_remaining_seconds { return "Unloads in \(Format.duration(ttl))" }
            return "Idle"
        }
    }

    /// "aside · Codex in T3 · laptop", and how many others when several are at it.
    var callerText: String? {
        guard let first = callers?.first else { return nil }
        let others = (callers?.count ?? 1) - 1
        return ([first.name, first.origin].filter { !$0.isEmpty } + (others > 0 ? ["+\(others)"] : [])).joined(separator: " · ")
    }

    /// Short text beside the menu bar icon: who, then how fast.
    var menuBarText: String {
        let who = callers?.first.map { Format.short($0.name) + " · " } ?? ""
        return switch state {
        case .generating: "\(who)\(Int(tokensPerSecond.rounded())) tok/s"
        case .prefilling: "\(who)\(Int((dialProgress * 100).rounded()))%"
        case .loading: "\(who)Loading"
        case .offline: "Off"
        case .ready, .idle: ""
        }
    }
}

enum Format {
    static func gb(_ bytes: Double) -> String {
        String(format: bytes >= 10 * 1_073_741_824 ? "%.0f GB" : "%.1f GB", bytes / 1_073_741_824)
    }

    static func watts(_ w: Double?) -> String { w.map { "\(Int($0.rounded())) W" } ?? "–" }

    static func count(_ n: Double) -> String {
        switch n {
        case 1_000_000...: String(format: "%.1fM", n / 1_000_000)
        case 10_000...: String(format: "%.0fk", n / 1000)
        case 1000...: String(format: "%.1fk", n / 1000)
        default: String(Int(n))
        }
    }

    static func duration(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        return m >= 60 ? "\(m / 60)h \(String(format: "%02d", m % 60))m" : (m > 0 ? "\(m)m" : "\(Int(seconds))s")
    }

    /// "11:18–11:33" today, "17 Dec 11:18–11:33" before that, one time when it was brief.
    static func span(_ start: Date, _ end: Date, now: Date = Date()) -> String {
        let time = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB"))
        let day = Calendar.current.isDate(start, inSameDayAs: now) ? "" : start.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB"))) + " "
        let from = start.formatted(time), to = end.formatted(time)
        return day + (from == to ? from : "\(from)–\(to)")
    }

    /// Room for a name in the menu bar.
    static func short(_ name: String) -> String { name.count > 14 ? name.prefix(13) + "…" : name }

    /// "Qwen4-35B-A3B-oQ3e-mtp" reads better without the quant suffixes.
    static func modelName(_ id: String) -> String {
        id.split(separator: "/").last.map(String.init) ?? id
    }
}

