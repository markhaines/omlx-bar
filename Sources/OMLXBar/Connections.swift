import Foundation

/// One client connection to oMLX.
struct Connection: Hashable {
    /// oMLX's side: which of this Mac's addresses the client dialled.
    var server: String
    var ip: String
    var port: Int

    /// The client is on this Mac.
    var isLocal: Bool { ip == server || ip.hasPrefix("127.") }
}

/// Works out which open connections have a request in flight. oMLX does not say, and clients keep idle
/// connections open, so it is read from each connection's byte counters.
struct ConnectionTracker {
    struct Traffic {
        var bytesIn: Int
        var bytesOut: Int
        /// When the client last sent something.
        var lastRequest: Date
        /// Samples in a row where the server sent and the client did not: a reply being streamed.
        var streaming = 0

        /// Sent a request and has had nothing back yet, or is part way through a stream.
        var isBusy: Bool { (bytesIn > 0 && bytesOut == 0) || streaming >= 2 }
    }

    private(set) var traffic: [Connection: Traffic] = [:]

    mutating func update(_ sample: [Connection: (in: Int, out: Int)], at now: Date) {
        var next: [Connection: Traffic] = [:]
        for (connection, bytes) in sample {
            guard var t = traffic[connection] else {
                next[connection] = Traffic(bytesIn: bytes.in, bytesOut: bytes.out,
                                           lastRequest: bytes.in > 0 ? now : .distantPast)
                continue
            }
            let sent = bytes.in > t.bytesIn, received = bytes.out > t.bytesOut
            if sent { t.lastRequest = now }
            t.streaming = received && !sent ? t.streaming + 1 : 0
            t.bytesIn = bytes.in
            t.bytesOut = bytes.out
            next[connection] = t
        }
        traffic = next
    }

    /// The `count` connections most likely to own the requests in flight. oMLX serves in order of arrival, so the
    /// one that has waited longest comes first: it is being served and the rest are queued.
    func busy(_ count: Int, where eligible: (Connection) -> Bool) -> [Connection] {
        let likely = traffic.filter { $0.value.bytesIn > 0 && eligible($0.key) }
            .sorted { a, b in
                if a.value.isBusy != b.value.isBusy { return a.value.isBusy }
                if a.value.lastRequest != b.value.lastRequest { return a.value.lastRequest > b.value.lastRequest }
                return a.key.port > b.key.port
            }
            .prefix(max(0, count))
        let served = likely.filter(\.value.isBusy).sorted { $0.value.lastRequest < $1.value.lastRequest }
        return (served + likely.filter { !$0.value.isBusy }).map(\.key)
    }

    /// `nettop -m tcp -p PID -L 1 -x -n -J bytes_in,bytes_out`, one line per connection:
    /// `tcp4 192.168.1.10:8000<->192.168.1.20:55482,1834,0,`
    static func parse(_ nettop: String, port: Int) -> [Connection: (in: Int, out: Int)] {
        var found: [Connection: (in: Int, out: Int)] = [:]
        for line in nettop.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let ends = fields[0].split(separator: " ").last?.components(separatedBy: "<->"),
                  ends.count == 2, let server = split(ends[0]), let client = split(ends[1]), server.port == port,
                  let received = Int(fields[1]), let sent = Int(fields[2]) else { continue }
            found[Connection(server: server.ip, ip: client.ip, port: client.port)] = (received, sent)
        }
        return found
    }

    private static func split(_ end: String) -> (ip: String, port: Int)? {
        guard let colon = end.lastIndex(of: ":"), let port = Int(end[end.index(after: colon)...]) else { return nil }
        return (String(end[..<colon]), port)
    }
}
