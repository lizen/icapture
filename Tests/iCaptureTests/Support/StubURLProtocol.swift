import Foundation
import os

/// A protocol that returns preset responses to `URLSession` without the network.
/// Tests in one class run serially, so a single shared state is enough.
final class StubURLProtocol: URLProtocol {
    private enum Canned {
        case response(status: Int, body: Data)
        case failure(URLError)
    }

    private static let canned = OSAllocatedUnfairLock<Canned?>(initialState: nil)
    /// Responses handed out one per request before falling back to `canned`. Set with `respondInOrder`.
    private static let queue = OSAllocatedUnfairLock<[Canned]>(initialState: [])
    private static let recorded = OSAllocatedUnfairLock<[Data]>(initialState: [])

    static func respond(status: Int, body: String) {
        reset()
        canned.withLock { $0 = .response(status: status, body: Data(body.utf8)) }
    }

    static func fail(_ error: URLError) {
        reset()
        canned.withLock { $0 = .failure(error) }
    }

    /// One response per request, in order. Requests past the end fail with `URLError(.unknown)`.
    static func respondInOrder(_ responses: [(status: Int, body: String)]) {
        reset()
        queue.withLock { $0 = responses.map { .response(status: $0.status, body: Data($0.body.utf8)) } }
    }

    /// Bodies of the requests received since the last `respond`, `fail` or `respondInOrder`, in order.
    static var requestBodies: [Data] { recorded.withLock { $0 } }

    private static func reset() {
        canned.withLock { $0 = nil }
        queue.withLock { $0 = [] }
        recorded.withLock { $0 = [] }
    }

    /// URLSession moves the body into `httpBodyStream` before it reaches a protocol.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let requestBody = Self.body(of: request)
        Self.recorded.withLock { $0.append(requestBody) }
        let next = Self.queue.withLock { queue in queue.isEmpty ? nil : queue.removeFirst() }
        switch next ?? Self.canned.withLock({ $0 }) {
        case .response(let status, let body):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": status == 200 ? "text/event-stream" : "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
        }
    }

    override func stopLoading() {}
}

extension URLSession {
    static let stubbed: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }()
}
