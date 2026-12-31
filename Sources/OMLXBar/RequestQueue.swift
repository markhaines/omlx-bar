import Foundation

/// Works out whose requests finished. oMLX only gives a running total, and by the time it goes up the next
/// request is already being served, so the finished ones are looked for in the queue as it was one look earlier.
struct RequestQueue {
    struct Request {
        /// The time tells one request from the next on a connection that is kept open.
        struct ID: Hashable {
            var connection: Connection
            var sent: Date
        }

        var id: ID
        var caller: Caller
        var model = ""
    }

    private var before: [Request] = []
    private var now: [Request] = []
    /// Already counted but still showing as in hand.
    private var counted: [Request] = []

    var inHand: [Request.ID] { now.map(\.id) }

    /// The requests in hand at this look, in the order oMLX will serve them.
    mutating func look(_ requests: [Request]) {
        counted.removeAll { c in !requests.contains { $0.id == c.id } }
        before = now
        now = requests.filter { r in !counted.contains { $0.id == r.id } }
    }

    /// The `count` requests that finished since the last call. Shorter than `count` when some
    /// came and went between two looks.
    mutating func finished(_ count: Int) -> [Request] {
        let gone = before.filter { b in !now.contains { $0.id == b.id } }
        let done = (gone + now).prefix(max(0, count))
        counted += done
        now.removeAll { n in done.contains { $0.id == n.id } }
        before = []
        return Array(done)
    }

    /// Fills in names that were still being looked up at the last look.
    mutating func rename(_ name: (Request.ID) -> Caller?) {
        for i in now.indices { now[i].caller = name(now[i].id) ?? now[i].caller }
    }
}
