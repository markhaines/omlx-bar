import Foundation

/// Open WebUI calls oMLX itself for everyone signed in to it, so the connection only leads to its container.
/// Its own database says whose reply is being written. Read-only, and never the messages themselves.
enum OpenWebUI {
    static let container = "open-webui"

    /// An answer Open WebUI is writing or has written.
    struct Reply: Codable, Equatable {
        var id: String
        var user: String
        var model: String
        var isDone: Bool
        /// Seconds since it was asked for, and since it last changed.
        var age: Int
        var quiet: Int
    }

    /// The latest replies, or nil when the machine did not answer.
    static func replies(on c: Connection) async -> [Reply]? {
        guard case .docker(_, let ssh) = CallerLookup.machines[c.ip] else { return nil }
        let script = "docker exec \(container) python3 -c \(Shell.quote(query))"
        guard let out = await CallerLookup.ssh(ssh, script, timeout: 2.5) else { return nil }
        return try? JSONDecoder().decode([Reply].self, from: Data(out.utf8))
    }

    /// The reply a new request belongs to. `claimed` are those of the other requests in hand, so two people
    /// asking at once are both named.
    static func reply(in replies: [Reply], model: String, claimed: Set<String>) -> Reply? {
        // Open WebUI can put a prefix on a connection's models: "local.Qwen4".
        let ours = replies.filter { $0.model == model || $0.model.hasSuffix("." + model) }
        // A new request comes right after its reply was saved or changed. An unfinished one that has been quiet
        // broke off, or waits for an approval.
        let running = ours.filter { !$0.isDone && $0.quiet < 120 }.sorted { $0.age < $1.age }
        // Once a reply is done, Open WebUI asks for a chat title, tags and follow-up questions.
        return running.first { !claimed.contains($0.id) } ?? running.first
            ?? ours.filter { $0.isDone && $0.quiet < 20 }.min { $0.quiet < $1.quiet }
    }

    private static let query = """
        import json, sqlite3, time
        db = sqlite3.connect("file:/app/backend/data/webui.db?mode=ro", uri=True, timeout=1)
        rows = db.execute('''select m.id, u.name, coalesce(nullif(b.base_model_id, ''), m.model_id, ''),
            m.done is null or m.done != 0, m.created_at, m.updated_at
            from chat_message m join user u on u.id = m.user_id left join model b on b.id = m.model_id
            where m.role = 'assistant' order by m.created_at desc limit 20''')
        now = time.time()
        ago = lambda t: int(now - ((t or 0) / 1000 if (t or 0) > 1e10 else (t or 0)))
        print(json.dumps([dict(id=r[0], user=r[1], model=r[2], isDone=bool(r[3]), age=ago(r[4]), quiet=ago(r[5])) for r in rows]))
        """
}
