//
//  SignetFaucetServiceTests.swift
//  ArkéTests
//
//  How one answer from arke.cash/api/faucet becomes a response, a typed
//  error and a local cooldown (Docs/Features/Signet_Faucet.md, "API
//  Documentation"). The decision is pinned on the pure decoder; the
//  cooldown is driven end to end through a URLProtocol stub so the
//  Retry-After header really comes off the HTTPURLResponse. Nothing here
//  talks to the live faucet.
//

import Testing
import Foundation

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

// MARK: - Test doubles

/// Scripted HTTP answers for the faucet URL, served in order; records every request.
private nonisolated final class FaucetStubProtocol: URLProtocol {
    struct Answer {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var script: [Answer] = []
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

    static func reset(_ answers: [Answer]) {
        lock.lock(); defer { lock.unlock() }
        script = answers
        recorded = []
    }

    static func enqueue(_ answer: Answer) {
        lock.lock(); defer { lock.unlock() }
        script.append(answer)
    }

    static var requestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return recorded.count
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FaucetStubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let answer = Self.script.isEmpty ? nil : Self.script.removeFirst()
        Self.lock.unlock()

        guard let answer, let url = request.url,
              let response = HTTPURLResponse(
                url: url, statusCode: answer.statusCode, httpVersion: "HTTP/1.1", headerFields: answer.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Settable clock handed to the service as its `now`.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}

// MARK: - Fixtures (the route's actual bodies)

private let ipLimitMessage = "Too many faucet requests from your network. Try again in 40 minutes."
private let dailyCapMessage = "The faucet has given out all its signet sats for today. Try again in 9 hours."
private let unavailableMessage = "The faucet is unavailable right now. Try again later."

private func json(_ string: String) -> Data { Data(string.utf8) }

private func rateLimitedBody(message: String, retryAfter: Int) -> Data {
    json("""
    {"statusCode":429,"statusMessage":"Too Many Requests","message":"\(message)","data":{"retry_after":\(retryAfter)}}
    """)
}

private func decode(_ status: Int, header: String? = nil, body: Data) throws -> SignetFaucetResponse {
    try SignetFaucetService.decodeResponse(statusCode: status, retryAfterHeader: header, data: body)
}

// MARK: - Decision: one HTTP answer → response or typed error

@Suite("Signet faucet response decision")
struct SignetFaucetDecisionTests {

    @Test("429 with a body: the server's message as-is and data.retry_after, even when the header disagrees")
    func rateLimitedBodyWins() throws {
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: "999", body: rateLimitedBody(message: ipLimitMessage, retryAfter: 2400))
        }
        guard case .rateLimited(let message, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == ipLimitMessage)
        #expect(seconds == 2400)
        // Shown to the tester verbatim: no "Server Error:" prefix
        #expect(error?.localizedDescription == ipLimitMessage)
    }

    @Test("429 whose data is not the retry object still carries the server's message")
    func rateLimitedWithForeignData() throws {
        let body = json(#"{"statusCode":429,"message":"\#(ipLimitMessage)","data":"ratelimit"}"#)
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: "90", body: body)
        }
        guard case .rateLimited(let message, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == ipLimitMessage)
        #expect(seconds == 90)
    }

    @Test("A 2xx with an unreadable body is an invalid response, not a network error")
    func successWithUnreadableBody() throws {
        let error = #expect(throws: FaucetError.self) {
            try decode(200, body: json("<html>upstream proxy page</html>"))
        }
        guard case .invalidResponse? = error else {
            Issue.record("expected invalidResponse, got \(String(describing: error))")
            return
        }
    }

    @Test("The cooldown line counts seconds under a minute, rounds minutes up above it, and never says zero")
    func cooldownDescription() {
        let seconds45 = FaucetError.cooldownDescription(seconds: 45)
        #expect(seconds45.contains("45"))
        #expect(!seconds45.contains("minute"))

        let minute1 = FaucetError.cooldownDescription(seconds: 60)
        #expect(minute1.contains("1 minute"))
        #expect(FaucetError.cooldownDescription(seconds: 61).contains("2 minute"))
        #expect(FaucetError.cooldownDescription(seconds: 2400).contains("40 minute"))

        let boundary = FaucetError.cooldownDescription(seconds: 0)
        #expect(!boundary.contains("0 second"))
        #expect(boundary.contains("1 second"))
    }

    @Test("429 daily cap reads the same way")
    func rateLimitedDailyCap() throws {
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: "32400", body: rateLimitedBody(message: dailyCapMessage, retryAfter: 32400))
        }
        guard case .rateLimited(let message, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == dailyCapMessage)
        #expect(seconds == 32400)
    }

    @Test("429 without data.retry_after falls back to the Retry-After header")
    func rateLimitedHeaderFallback() throws {
        let body = json(#"{"statusCode":429,"message":"\#(ipLimitMessage)"}"#)
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: "120", body: body)
        }
        guard case .rateLimited(let message, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == ipLimitMessage)
        #expect(seconds == 120)
    }

    @Test("429 with only a header: wait from the header, countdown text instead of a message")
    func rateLimitedHeaderOnly() throws {
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: "120", body: Data())
        }
        guard case .rateLimited(let message, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(message == nil)
        #expect(seconds == 120)
        #expect(error?.localizedDescription == FaucetError.cooldownDescription(seconds: 120))
    }

    @Test("429 with neither body nor header still arms a default wait")
    func rateLimitedNoWaitInformation() throws {
        let error = #expect(throws: FaucetError.self) {
            try decode(429, header: nil, body: json("{}"))
        }
        guard case .rateLimited(_, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(seconds == SignetFaucetService.defaultRetryAfterSeconds)
    }

    @Test("Non-positive and non-numeric waits are ignored")
    func retryAfterParsing() {
        #expect(SignetFaucetService.retryAfterSeconds(body: nil, header: "0") == SignetFaucetService.defaultRetryAfterSeconds)
        #expect(SignetFaucetService.retryAfterSeconds(body: nil, header: "Wed, 21 Oct 2026 07:28:00 GMT") == SignetFaucetService.defaultRetryAfterSeconds)
        #expect(SignetFaucetService.retryAfterSeconds(body: nil, header: " 45 ") == 45)
    }

    @Test("503 is a temporary failure carrying the server's message, not a generic server error")
    func unavailable() throws {
        let body = json(#"{"statusCode":503,"message":"\#(unavailableMessage)"}"#)
        let error = #expect(throws: FaucetError.self) {
            try decode(503, body: body)
        }
        guard case .unavailable(let message)? = error else {
            Issue.record("expected unavailable, got \(String(describing: error))")
            return
        }
        #expect(message == unavailableMessage)
        #expect(error?.localizedDescription == unavailableMessage)
    }

    @Test("200 decodes the success envelope")
    func success() throws {
        let response = try decode(200, body: json(#"{"success":true,"data":{"txid":"abc"},"amount":10000}"#))
        #expect(response.isSuccess)
        #expect(response.amount == 10000)
    }

    @Test("400 and 500 keep their previous mapping")
    func unchangedErrors() throws {
        let invalid = #expect(throws: FaucetError.self) {
            try decode(400, body: json(#"{"statusCode":400,"message":"Invalid Ark address"}"#))
        }
        guard case .invalidAddress? = invalid else {
            Issue.record("expected invalidAddress, got \(String(describing: invalid))")
            return
        }

        let failed = #expect(throws: FaucetError.self) {
            try decode(500, body: json(#"{"statusCode":500,"message":"Failed to send funds"}"#))
        }
        guard case .serverError(let message)? = failed else {
            Issue.record("expected serverError, got \(String(describing: failed))")
            return
        }
        #expect(message == "Failed to send funds")
        #expect(failed?.localizedDescription == "Server Error: Failed to send funds")
    }
}

// MARK: - Cooldown through the service

@Suite("Signet faucet cooldown", .serialized)
@MainActor
struct SignetFaucetCooldownTests {

    private func makeService(clock: TestClock) -> SignetFaucetService {
        SignetFaucetService(
            taskManager: TaskDeduplicationManager(),
            urlSession: FaucetStubProtocol.session(),
            now: { clock.now }
        )
    }

    @Test("A 429 arms the cooldown, later calls are refused locally, and it clears once the wait has passed")
    func cooldownLifecycle() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(start)
        let service = makeService(clock: clock)
        FaucetStubProtocol.reset([
            .init(statusCode: 429, headers: ["Retry-After": "2400"],
                  body: rateLimitedBody(message: ipLimitMessage, retryAfter: 2400))
        ])

        #expect(service.canMakeRequest)

        // 1. The server limits us
        let first = await #expect(throws: FaucetError.self) {
            _ = try await service.requestFaucet(toAddress: "tark1test")
        }
        guard case .rateLimited(let message, let seconds)? = first else {
            Issue.record("expected rateLimited, got \(String(describing: first))")
            return
        }
        #expect(message == ipLimitMessage)
        #expect(seconds == 2400)
        #expect(service.rateLimitedUntil == start.addingTimeInterval(2400))
        #expect(service.canMakeRequest == false)
        #expect(FaucetStubProtocol.requestCount == 1)

        // 2. Ten minutes later: refused locally, no network, countdown text
        clock.advance(by: 600)
        let second = await #expect(throws: FaucetError.self) {
            _ = try await service.requestFaucet(toAddress: "tark1test")
        }
        guard case .rateLimited(let localMessage, let remaining)? = second else {
            Issue.record("expected local rateLimited, got \(String(describing: second))")
            return
        }
        #expect(localMessage == nil)
        #expect(remaining == 1800)
        #expect(service.remainingCooldownTime == 1800)
        #expect(FaucetStubProtocol.requestCount == 1)

        // 3. The wait has passed: the request goes out and a success clears the cooldown
        clock.advance(by: 1801)
        #expect(service.canMakeRequest)
        FaucetStubProtocol.enqueue(.init(
            statusCode: 200, headers: [:], body: json(#"{"success":true,"data":{},"amount":10000}"#)
        ))
        let response = try await service.requestFaucet(toAddress: "tark1test")
        #expect(response.isSuccess)
        #expect(service.rateLimitedUntil == nil)
        #expect(FaucetStubProtocol.requestCount == 2)
    }

    @Test("The Retry-After header is read off the real HTTPURLResponse when the body has no wait")
    func headerFallbackThroughURLSession() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(start)
        let service = makeService(clock: clock)
        FaucetStubProtocol.reset([
            .init(statusCode: 429, headers: ["Retry-After": "90"],
                  body: json(#"{"statusCode":429,"message":"\#(ipLimitMessage)"}"#))
        ])

        let error = await #expect(throws: FaucetError.self) {
            _ = try await service.requestFaucet(toAddress: "tark1test")
        }
        guard case .rateLimited(_, let seconds)? = error else {
            Issue.record("expected rateLimited, got \(String(describing: error))")
            return
        }
        #expect(seconds == 90)
        #expect(service.rateLimitedUntil == start.addingTimeInterval(90))
    }

    @Test("A 503 does not arm the cooldown")
    func unavailableLeavesRequestsAllowed() async throws {
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        let service = makeService(clock: clock)
        FaucetStubProtocol.reset([
            .init(statusCode: 503, headers: [:], body: json(#"{"statusCode":503,"message":"\#(unavailableMessage)"}"#))
        ])

        let error = await #expect(throws: FaucetError.self) {
            _ = try await service.requestFaucet(toAddress: "tark1test")
        }
        guard case .unavailable(let message)? = error else {
            Issue.record("expected unavailable, got \(String(describing: error))")
            return
        }
        #expect(message == unavailableMessage)
        #expect(service.rateLimitedUntil == nil)
        #expect(service.canMakeRequest)
    }
}
