import Foundation

/// The TUS steps the upload queue uses. `TUSTransfer` is the live one.
public protocol TUSTransferring: AnyObject, Sendable {
    var onOrphanCompletion: (@Sendable () -> Void)? { get set }
    func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL
    func offset(of url: URL, headers: [String: String]) async throws -> Int64
    func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64
    /// The last piece of a file, sent while the app is away. The server answers once it has put the whole file together, which
    /// can take minutes, and the system must not begin the piece again meanwhile.
    func sendLast(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64
    /// The app is on the screen and sends many small pieces, so they share one open connection. A piece sent this way ends
    /// when the app sleeps.
    func sendInFront(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64
    /// The line broke: what comes next gets a new connection.
    func leaveConnections()
    /// Waits for a piece of the upload at `url` that the system is still sending from before the app was closed.
    func takeOver(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws
    /// Nothing more is sent for now, so the system may let the app sleep.
    func doneForNow()
}

extension TUSTransferring {
    public func takeOver(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {}
    public func doneForNow() {}
    public func leaveConnections() {}
    public func sendLast(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        try await send(chunk: file, to: url, offset: offset, headers: headers, progress: progress)
    }
    public func sendInFront(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        try await send(chunk: file, to: url, offset: offset, headers: headers, progress: progress)
    }
}

/// Accepts every chunk after a short pause, for UI tests and previews. With `stalls` two fifths of a file arrive and
/// every later chunk hangs until it is cancelled, to show what a creator sees when the server stops answering.
public final class FixtureTUSTransfer: TUSTransferring, @unchecked Sendable {
    public var onOrphanCompletion: (@Sendable () -> Void)?
    private let lock = NSLock()
    private var sizes: [URL: Int64] = [:]
    /// What arrives before the stall.
    private var arriving: [URL: Int64] = [:]
    private let delay: Duration
    private let stalls: Bool

    public init(delay: Duration = .milliseconds(300), stalls: Bool = false) {
        self.delay = delay
        self.stalls = stalls
    }

    public func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        let url = endpoint.appending(path: UUID().uuidString)
        lock.withLock { arriving[url] = size * 2 / 5 }
        return url
    }

    public func offset(of url: URL, headers: [String: String]) async throws -> Int64 { lock.withLock { sizes[url] ?? 0 } }

    public func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        // URL resource values are cached per URL, and the chunk file is rewritten for every chunk.
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path())[.size]) as? NSNumber)?.int64Value ?? 0
        progress(size / 2)
        // Half the chunk goes, then nothing more: what a creator sees when the server stops answering mid-chunk.
        let early = stalls ? lock.withLock { arriving[url] } ?? 0 : 0
        if stalls, offset >= early { try await Task.sleep(for: .seconds(3600)) }
        try await Task.sleep(for: delay)
        progress(size)
        if stalls {
            lock.withLock { sizes[url] = early }
            return early
        }
        return lock.withLock {
            sizes[url] = offset + size
            return offset + size
        }
    }
}

/// TUS 1.0 against the api-videos proxy, one chunk per PATCH. Each chunk is sent from a file, so a background
/// URLSession can carry it while the app is suspended; create and HEAD go over a normal session.
public final class TUSTransfer: NSObject, TUSTransferring, URLSessionTaskDelegate, @unchecked Sendable {
    /// The identifier of the iOS background session for uploads.
    public static let backgroundIdentifier = "\(AppBrand.current.identifierPrefix).studio.uploads"

    private let control: URLSession
    private(set) var chunks: URLSession!
    private let lock = NSLock()
    // By the task itself: two sessions can both have a task number 1.
    private var waiting: [ObjectIdentifier: CheckedContinuation<HTTPURLResponse, any Error>] = [:]
    private var progress: [ObjectIdentifier: @Sendable (Int64) -> Void] = [:]
    private var finishEvents: (@Sendable () -> Void)?
    /// The system has told everything that happened while the app slept.
    private var eventsAreTold = false
    /// Called when a chunk finished that nobody awaits any more (the app was relaunched in the background).
    public var onOrphanCompletion: (@Sendable () -> Void)?

    /// `chunkConfiguration` is `.background(withIdentifier:)` on iOS; tests pass an ephemeral one.
    public init(chunkConfiguration: URLSessionConfiguration, control: URLSession = .shared) {
        self.control = control
        super.init()
        chunks = URLSession(configuration: chunkConfiguration, delegate: self, delegateQueue: nil)
    }

    /// The live transfer for this platform.
    public static func live() -> TUSTransfer {
        #if os(iOS)
            let configuration = URLSessionConfiguration.background(withIdentifier: backgroundIdentifier)
            configuration.sessionSendsLaunchEvents = true
            configuration.isDiscretionary = false
            // iOS begins a piece that breaks again by itself, for up to a week. One that never gets through comes back to
            // the queue, which makes the next one smaller.
            configuration.timeoutIntervalForResource = 1800
        #else
            let configuration = URLSessionConfiguration.default
        #endif
        // Without a word from the server for this long the system begins the piece again (in the background) or gives it
        // back to the queue, which asks the server where it is.
        configuration.timeoutIntervalForRequest = 120
        return TUSTransfer(chunkConfiguration: configuration)
    }

    /// Keeps the completion handler iOS gives when it relaunches the app for upload events.
    public func handleBackgroundEvents(_ completion: @escaping @Sendable () -> Void) {
        lock.withLock {
            finishEvents = completion
            eventsAreTold = false
        }
    }

    /// iOS lets the app sleep once this is called, so the next piece has to be on its way by then.
    private func letSleep() {
        let completion = lock.withLock { () -> (@Sendable () -> Void)? in
            guard eventsAreTold else { return nil }
            defer { finishEvents = nil }
            return finishEvents
        }
        if let completion { DispatchQueue.main.async { completion() } }
    }

    public func doneForNow() { letSleep() }

    private static let blockedHeaders: Set<String> = ["host", "content-length", "transfer-encoding", "cookie"]

    private func request(_ url: URL, _ method: String, _ headers: [String: String]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("1.0.0", forHTTPHeaderField: "Tus-Resumable")
        request.setAUNClient()
        for (key, value) in headers
        where !Self.blockedHeaders.contains(key.lowercased())
            && SafeInput.isSafeHeaderValue(key) && SafeInput.isSafeHeaderValue(value)
        {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }

    private static func check(_ response: URLResponse?, body: Data? = nil) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw CoreError.upload("no response") }
        if !(200..<300).contains(http.statusCode), let body, let refusal = Refusal.parse(body) {
            throw CoreError.refused(refusal)
        }
        if http.statusCode == 404, let body,
            let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            object["code"] as? String == Refusal.featureOff
        {
            throw CoreError.featureOff
        }
        switch http.statusCode {
        case 200..<300: return http
        case 401: throw CoreError.signInRequired
        case 403: throw CoreError.forbidden
        case 404, 410: throw CoreError.notFound
        // About this one request, not about the video: the server's own count says how to go on.
        case 413: throw CoreError.http(status: 409)
        default: throw CoreError.http(status: http.statusCode)
        }
    }

    /// Creates the upload; returns its URL.
    public func create(endpoint: URL, headers: [String: String], size: Int64, metadata: [String: String]) async throws -> URL {
        guard SafeInput.isSafeNetworkURL(endpoint) else { throw CoreError.forbidden }
        for key in metadata.keys where !SafeInput.isValidTUSMetadataKey(key) {
            throw CoreError.upload("invalid metadata key")
        }
        var request = request(endpoint, "POST", headers)
        request.setValue(String(size), forHTTPHeaderField: "Upload-Length")
        let encoded = metadata.sorted { $0.key < $1.key }
            .map { "\($0.key) \(Data($0.value.utf8).base64EncodedString())" }.joined(separator: ",")
        request.setValue(encoded, forHTTPHeaderField: "Upload-Metadata")
        let (body, response) = try await control.data(for: request)
        let http = try Self.check(response, body: body)
        guard let header = http.value(forHTTPHeaderField: "Location"),
            let location = URL(string: header, relativeTo: endpoint)?.absoluteURL
        else { throw CoreError.upload("no Location") }
        guard SafeInput.isSafeNetworkURL(location), SafeInput.sameOrigin(location, endpoint) else {
            throw CoreError.upload("untrusted Location")
        }
        return location
    }

    /// How many bytes the server has.
    public func offset(of url: URL, headers: [String: String]) async throws -> Int64 {
        guard SafeInput.isSafeNetworkURL(url) else { throw CoreError.forbidden }
        let (_, response) = try await control.data(for: request(url, "HEAD", headers))
        let http = try Self.check(response)
        guard let offset = http.value(forHTTPHeaderField: "Upload-Offset").flatMap(Int64.init) else {
            throw CoreError.upload("no Upload-Offset")
        }
        return offset
    }

    /// Sends one chunk (the whole of `file`) at `offset`; returns the server's new offset.
    public func send(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        try await send(try piece(for: url, offset: offset, headers: headers), file, over: chunks, onProgress)
    }

    /// Longer than the queue ever waits for an answer: the queue decides when a piece is lost, not the system.
    private static let longestAnswer: TimeInterval = 300

    public func sendLast(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        var request = try piece(for: url, offset: offset, headers: headers)
        request.timeoutInterval = Self.longestAnswer
        return try await send(request, file, over: chunks, onProgress)
    }

    public func leaveConnections() { control.flush {} }

    public func sendInFront(
        chunk file: URL, to url: URL, offset: Int64, headers: [String: String],
        progress onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        var request = try piece(for: url, offset: offset, headers: headers)
        request.timeoutInterval = Self.longestAnswer
        return try await send(request, file, over: control, onProgress)
    }

    private func piece(for url: URL, offset: Int64, headers: [String: String]) throws -> URLRequest {
        guard SafeInput.isSafeNetworkURL(url) else { throw CoreError.forbidden }
        var request = request(url, "PATCH", headers)
        request.setValue(String(offset), forHTTPHeaderField: "Upload-Offset")
        request.setValue("application/offset+octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func send(
        _ request: URLRequest, _ file: URL, over session: URLSession, _ onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let task = session.uploadTask(with: request, fromFile: file)
        task.taskDescription = request.url?.absoluteString
        if session !== chunks { task.delegate = self }
        let http = try Self.check(try await answer(to: task, progress: onProgress))
        guard let next = http.value(forHTTPHeaderField: "Upload-Offset").flatMap(Int64.init) else {
            throw CoreError.upload("no Upload-Offset")
        }
        return next
    }

    /// Waits for `task`, one that was just made or one from before the app was closed.
    private func answer(
        to task: URLSessionTask, progress onProgress: @escaping @Sendable (Int64) -> Void
    ) async throws -> HTTPURLResponse {
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.withLock {
                        waiting[ObjectIdentifier(task)] = continuation
                        progress[ObjectIdentifier(task)] = onProgress
                    }
                    task.resume()
                    letSleep()
                    // One from before may have ended before anybody waited for it.
                    if task.state == .completed { finish(task, error: task.error) }
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError where error.code == .cancelled {
            // Cancelled by the system and not by the app: a break like any other.
            throw Task.isCancelled ? CancellationError() : URLError(.networkConnectionLost)
        }
    }

    public func takeOver(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let earlier = await chunks.allTasks.filter {
            $0.taskDescription == url.absoluteString && ($0.state == .running || $0.state == .suspended)
        }
        for task in earlier {
            let isWaitedFor = lock.withLock { waiting[ObjectIdentifier(task)] != nil }
            // How it ended does not matter: the server is asked what it has.
            if !isWaitedFor { _ = try? await answer(to: task, progress: progress) }
            try Task.checkCancellation()
        }
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let handler = lock.withLock { progress[ObjectIdentifier(task)] }
        handler?(totalBytesSent)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if !finish(task, error: error) { onOrphanCompletion?() }
    }

    /// False when nobody waits for `task`.
    @discardableResult
    private func finish(_ task: URLSessionTask, error: (any Error)?) -> Bool {
        let continuation = lock.withLock {
            progress[ObjectIdentifier(task)] = nil
            return waiting.removeValue(forKey: ObjectIdentifier(task))
        }
        guard let continuation else { return false }
        if let error {
            continuation.resume(throwing: error)
        } else if let http = task.response as? HTTPURLResponse {
            continuation.resume(returning: http)
        } else {
            continuation.resume(throwing: CoreError.upload("no response"))
        }
        return true
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let isAsked = lock.withLock {
            eventsAreTold = true
            return finishEvents != nil
        }
        guard isAsked else { return }
        // Until the next piece is on its way. iOS gives a woken app about half a minute.
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak self] in self?.letSleep() }
    }
}
