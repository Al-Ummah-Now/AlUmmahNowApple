import AUNCoreBridge
import Foundation
import Testing

@testable import AUNStudio

/// The stream key is never logged, shown or put in an error report.
struct LiveStreamKeyTests {
    private let key = LiveStreamKey(FakeEdge.key)

    @Test func everyTextFormHidesTheKey() {
        let ingest = FakeEdge.ingest()
        var dumped = ""
        dump(ingest, to: &dumped)
        let failure = LiveFailure.refused(.invalid("x"))
        for text in ["\(key)", String(reflecting: key), "\(ingest)", String(reflecting: ingest), dumped, "\(failure)"] {
            #expect(!text.contains(FakeEdge.key))
        }
        #expect("\(key)" == LiveStreamKey.placeholder)
        #expect(key.reveal() == FakeEdge.key)
    }

    @Test func aFailureReportHasTheRequestAndTheAnswerWithoutTheKey() throws {
        let url = try #require(FakeEdge.ingest().folder).appending(path: "720/index.m3u8")
        // A server that repeats the address, with the key across the point where a long answer is cut.
        let answer = String(repeating: "x", count: 492) + FakeEdge.key + " " + url.absoluteString
        let failure = LiveRequestFailure(url: url, status: 500, response: answer, key: key)
        #expect(
            failure.request
                == "PUT https://live.example.test/ingest/\(FakeEdge.session)/\(LiveStreamKey.placeholder)/720/index.m3u8")
        #expect(failure.status == 500)
        #expect(!"\(failure)".contains("S3cret"))
        #expect(!"\(failure)".contains("1.S"))
    }

    @Test func aKeyThatHadToBeEncodedIsHiddenToo() {
        let odd = LiveStreamKey("a b/c")
        #expect(odd.removed(from: "x a b/c y a%20b%2Fc") == "x [stream key] y [stream key]")
    }

    /// The URL loading system puts the whole address, key included, in its error.
    @Test func aConnectionErrorLosesTheAddress() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LiveEdgeStub.self]
        let client = LiveEdgeClient(configuration: configuration)
        let folder = try #require(FakeEdge.ingest().folder)
        do {
            _ = try await client.put(Data([1]), to: folder.appending(path: "offline"), contentType: "video/mp4")
            Issue.record("no error")
        } catch {
            #expect(error as? LiveNoAnswer == LiveNoAnswer(code: URLError.notConnectedToInternet.rawValue))
            #expect(!"\(error) \(error as NSError) \((error as NSError).userInfo)".contains(FakeEdge.key))
        }
    }

    @Test func aRedirectIsNotFollowed() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LiveEdgeStub.self]
        let folder = try #require(FakeEdge.ingest().folder)
        let answer = try await LiveEdgeClient(configuration: configuration)
            .put(Data([1]), to: folder.appending(path: "redirect"), contentType: "video/mp4")
        #expect(answer.status == 302)
    }

    @Test func everyReportOfAStreamInTroubleIsClean() async throws {
        let edge = FakeEdge()
        edge.script(.none, .status(500, "error at /ingest/\(FakeEdge.key)/master.m3u8"), .status(403), .status(403))
        let reports = LiveBox<[LiveRequestFailure]>([])
        var dependencies = LiveSender.Dependencies(
            edge: edge, refresh: { FakeEdge.ingest() }, numbers: MemoryLiveNumbers())
        dependencies.pause = { _ in }
        dependencies.report = { failure in reports.change { $0.append(failure) } }
        let sender = try #require(
            LiveSender(ingest: FakeEdge.ingest(), format: LiveFormat(isUpright: false), dependencies: dependencies))
        await sender.add(initialization: Data([1]), run: 0)
        await sender.add(Data([1]), run: 0, duration: 2, date: Date(), bitrate: 1)
        let outcome = await sender.run()
        #expect(outcome == .failed(.keyRefused))
        #expect(reports.value.count == 4)
        #expect(!"\(reports.value) \(outcome)".contains(FakeEdge.key))
    }
}

/// `offline` has no connection; `redirect` points to another host.
private final class LiveEdgeStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, let target = URL(string: "https://elsewhere.example.test/"),
            url.lastPathComponent == "redirect",
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": target.absoluteString])
        else {
            let info = [NSURLErrorFailingURLStringErrorKey: request.url?.absoluteString ?? ""]
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet, userInfo: info))
            return
        }
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}
