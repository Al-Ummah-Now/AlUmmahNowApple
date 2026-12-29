import Darwin
import Foundation
import Testing

/// A line to the server: its speed, its delay and how it breaks. Times are as in the spec; `scale` runs them faster.
struct Line: Sendable, CustomTestStringConvertible {
    var name: String
    var bitsPerSecond: Double
    var delay: Double
    /// The connection is cut after a time in this range.
    var cuts: ClosedRange<Double>?
    /// Seconds with a connection, then seconds without one.
    var onOff: (on: Double, off: Double)?
    var scale: Double = 1

    var testDescription: String { name }

    static let verySlow = Line(name: "very slow", bitsPerSecond: 64_000, delay: 0.8)
    static let slowAndBroken = Line(name: "slow and broken", bitsPerSecond: 128_000, delay: 0.6, cuts: 20...90)
    static let comesAndGoes = Line(name: "comes and goes", bitsPerSecond: 1_000_000, delay: 0.2, onOff: (60, 120))
    static let good = Line(name: "good", bitsPerSecond: 50_000_000, delay: 0.04)
    /// Nothing in the way: behind the slow-line proxy of the main repository, which is the line then.
    static let none = Line(name: "none", bitsPerSecond: 1e12, delay: 0)

    func faster(_ scale: Double) -> Line {
        var line = self
        line.scale = scale
        return line
    }
}

/// A TUS server on the loopback address behind a slow, breaking line. It never touches the computer's own network.
/// `keepsCutPieces`: the bytes of a piece whose connection broke are kept (the new server) or dropped (today's).
final class SlowLineServer: @unchecked Sendable {
    let line: Line
    let keepsCutPieces: Bool
    private let lock = NSLock()
    private let listener: Int32
    private(set) var port: UInt16 = 0
    private let started = Date()
    private var closed = false

    private var _stored = Data()
    private var _length = 0
    private var _bodyBytes = 0
    private var _creates = 0
    private var _cuts = 0
    private var _pieces: [Int] = []
    private var _tokens: Set<String> = []
    private var _down = false
    private var _lastAnswer = 0.0
    /// Seconds the server takes to answer once it has the whole file.
    var lastAnswer: Double {
        get { lock.withLock { _lastAnswer } }
        set { lock.withLock { _lastAnswer = newValue } }
    }
    private var writer = 0
    private var nextFree = Date.distantPast
    private var overslept = 0.0
    private var random: UInt64 = 0x9E37_79B9_7F4A_7C15
    /// Requests need one of these tokens; none: every request is let in.
    var tokens: Set<String> {
        get { lock.withLock { _tokens } }
        set { lock.withLock { _tokens = newValue } }
    }
    /// Every request is answered 503.
    var isDown: Bool {
        get { lock.withLock { _down } }
        set { lock.withLock { _down = newValue } }
    }

    var stored: Data { lock.withLock { _stored } }
    /// Every byte of a piece that came over the line, also those that were lost.
    var bodyBytes: Int { lock.withLock { _bodyBytes } }
    var creates: Int { lock.withLock { _creates } }
    var cuts: Int { lock.withLock { _cuts } }
    /// The size of every piece that was begun.
    var pieces: [Int] { lock.withLock { _pieces } }
    var endpoint: URL { URL(string: "http://127.0.0.1:\(port)/api/videos/tus")! }

    /// `at`: a fixed port; without one the system picks a free one.
    init(_ line: Line, keepsCutPieces: Bool, at fixed: UInt16 = 0) throws {
        self.line = line
        self.keepsCutPieces = keepsCutPieces
        listener = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, 4)
        // Small buffers: what is sent is what arrived, as far as a computer talking to itself can do that.
        var buffer: Int32 = 16_384
        setsockopt(listener, SOL_SOCKET, SO_RCVBUF, &buffer, 4)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = fixed.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 32) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard bound else { throw POSIXError(.EADDRNOTAVAIL) }
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in accept() }
    }

    func stop() {
        lock.withLock { closed = true }
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    private func accept() {
        while !lock.withLock({ closed }) {
            let connection = Darwin.accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            var yes: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
            Thread.detachNewThread { [self] in serve(connection) }
        }
    }

    // MARK: The line

    private var elapsed: Double { Date().timeIntervalSince(started) * line.scale }

    private var isOn: Bool {
        guard let onOff = line.onOff else { return true }
        return elapsed.truncatingRemainder(dividingBy: onOff.on + onOff.off) < onOff.on
    }

    private func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: max(0, seconds / line.scale)) }

    /// Waits until these bytes have come over the line, which all connections share.
    private func carry(_ bytes: Int) {
        let time = Double(bytes) * 8 / line.bitsPerSecond / line.scale
        let until = lock.withLock { () -> Date in
            nextFree = max(nextFree, Date().addingTimeInterval(-overslept)).addingTimeInterval(time)
            return nextFree
        }
        Thread.sleep(forTimeInterval: max(0, until.timeIntervalSinceNow))
        // A thread that slept a little too long catches up, or the line would be slower than it says. A line on which nothing
        // was sent has nothing to catch up: it would take the next piece at once, and look much faster than it is.
        lock.withLock { overslept = min(0.25, max(0, -until.timeIntervalSinceNow)) }
    }

    private func cutTime() -> Double? {
        guard let cuts = line.cuts else { return nil }
        let value = lock.withLock { () -> UInt64 in
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return random >> 33
        }
        return elapsed + cuts.lowerBound + Double(value % 1000) / 1000 * (cuts.upperBound - cuts.lowerBound)
    }

    private func isBroken(_ cut: Double?) -> Bool { !isOn || cut.map { elapsed > $0 } == true }

    // MARK: Requests

    private struct Head {
        var method: String
        var headers: [String: String]
        var rest: Data
    }

    /// One connection, for as many requests as the client sends on it and the line lets through.
    private func serve(_ connection: Int32) {
        defer { close(connection) }
        let cut = cutTime()
        guard isOn else { return reset(connection) }
        while let head = readHead(connection, cut) {
            wait(line.delay)
            if isBroken(cut) { return reset(connection) }
            guard respond(connection, head, cut) else { return }
        }
    }

    /// False when the connection is over.
    private func respond(_ connection: Int32, _ head: Head, _ cut: Double?) -> Bool {
        let (down, allowed) = lock.withLock {
            (_down, _tokens.isEmpty || _tokens.contains(head.headers["authorization"] ?? ""))
        }
        if down || !allowed {
            guard readBody(connection, head, cut, { _ in }) else { return false }
            return answer(connection, down ? 503 : 401)
        }
        switch head.method {
        case "POST":
            lock.withLock {
                _creates += 1
                _length = Int(head.headers["upload-length"] ?? "") ?? 0
                _stored = Data()
            }
            return answer(connection, 201, ["Location": "/api/videos/tus/upload-\(creates)"])
        case "HEAD":
            // It ends a piece that is still open, as the new server does.
            let stored = lock.withLock { () -> Int in
                if keepsCutPieces { writer += 1 }
                return _stored.count
            }
            return answer(connection, 200, ["Upload-Offset": String(stored)])
        default: return patch(connection, head, cut)
        }
    }

    private func patch(_ connection: Int32, _ head: Head, _ cut: Double?) -> Bool {
        let offset = Int(head.headers["upload-offset"] ?? "") ?? -1
        let mine = lock.withLock { () -> Int? in
            guard offset == _stored.count else { return nil }
            _pieces.append(Int(head.headers["content-length"] ?? "") ?? 0)
            writer += 1
            return writer
        }
        guard let mine else {
            guard readBody(connection, head, cut, { _ in }) else { return false }
            return answer(connection, 409, ["Upload-Offset": String(stored.count)])
        }
        var piece = Data()
        let isWhole = readBody(connection, head, cut) { bytes in
            piece.append(bytes)
            take(bytes, mine)
        }
        guard isWhole else { return false }
        let end = lock.withLock { () -> Int in
            if !keepsCutPieces, writer == mine, _stored.count == offset { _stored.append(piece) }
            return _stored.count
        }
        if end == lock.withLock({ _length }) { Thread.sleep(forTimeInterval: lastAnswer) }
        return answer(connection, 204, ["Upload-Offset": String(end)])
    }

    /// False when the line broke before the last byte.
    private func readBody(_ connection: Int32, _ head: Head, _ cut: Double?, _ take: (Data) -> Void) -> Bool {
        let length = Int(head.headers["content-length"] ?? "") ?? 0
        var count = head.rest.count
        if count > 0 { take(head.rest) }
        while count < length {
            guard let bytes = receive(connection, upTo: min(8192, length - count), cut) else { return false }
            carry(bytes.count)
            count += bytes.count
            take(bytes)
        }
        if isBroken(cut) {
            reset(connection)
            return false
        }
        return true
    }

    /// The next bytes, or nil when the line broke or the client left.
    private func receive(_ connection: Int32, upTo most: Int, _ cut: Double?) -> Data? {
        var buffer = [UInt8](repeating: 0, count: most)
        while true {
            if isBroken(cut) {
                reset(connection)
                return nil
            }
            if lock.withLock({ closed }) { return nil }
            var waiting = pollfd(fd: connection, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 50) >= 0 else { return nil }
            guard waiting.revents != 0 else { continue }
            let count = recv(connection, &buffer, most, 0)
            return count > 0 ? Data(buffer[0..<count]) : nil
        }
    }

    private func take(_ bytes: Data, _ mine: Int) {
        lock.withLock {
            _bodyBytes += bytes.count
            if keepsCutPieces, writer == mine { _stored.append(bytes) }
        }
    }

    private func readHead(_ connection: Int32, _ cut: Double?) -> Head? {
        var data = Data()
        let end = Data("\r\n\r\n".utf8)
        while data.count < 65_536 {
            if let range = data.range(of: end) {
                let lines = (String(bytes: data[..<range.lowerBound], encoding: .utf8) ?? "").components(separatedBy: "\r\n")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                let method = lines.first?.split(separator: " ").first.map(String.init) ?? ""
                return Head(method: method, headers: headers, rest: Data(data[range.upperBound...]))
            }
            guard let bytes = receive(connection, upTo: 2048, cut) else { return nil }
            data.append(bytes)
        }
        return nil
    }

    private func answer(_ connection: Int32, _ status: Int, _ headers: [String: String] = [:]) -> Bool {
        var text = "HTTP/1.1 \(status) Answer\r\nTus-Resumable: 1.0.0\r\n"
        if status != 204 { text += "Content-Length: 0\r\n" }
        for (key, value) in headers { text += "\(key): \(value)\r\n" }
        let bytes = Array((text + "\r\n").utf8)
        return Darwin.send(connection, bytes, bytes.count, 0) == bytes.count
    }

    /// The connection breaks, as when a phone loses its network.
    private func reset(_ connection: Int32) {
        lock.withLock { _cuts += 1 }
        var linger = linger(l_onoff: 1, l_linger: 0)
        setsockopt(connection, SOL_SOCKET, SO_LINGER, &linger, socklen_t(MemoryLayout<Darwin.linger>.size))
    }
}
