import Foundation
import XCTest
@testable import TokenMeterCore

final class ClaudeCredentialCacheTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testSourceIsReadOnceWhileTheCopyIsValid() throws {
        let source = CountingSource([ClaudeCredential(accessToken: "a", expiresAt: start.addingTimeInterval(8 * 3600))])
        let store = MemoryStore()
        let clock = Clock(start)
        let cache = CachingClaudeCredentialProvider(source: source, store: store, now: { clock.now })

        for _ in 0..<10 {
            XCTAssertEqual(try cache.credential().accessToken, "a")
            clock.advance(5 * 60)
        }
        XCTAssertEqual(source.reads, 1)
        XCTAssertEqual(store.saved?.accessToken, "a")
    }

    func testStoredCopySurvivesARelaunch() throws {
        let store = MemoryStore()
        store.saved = ClaudeCredential(accessToken: "kept", expiresAt: start.addingTimeInterval(3600))
        let source = CountingSource([])
        let cache = CachingClaudeCredentialProvider(source: source, store: store, now: { [start] in start })

        XCTAssertEqual(try cache.credential().accessToken, "kept")
        XCTAssertEqual(source.reads, 0)
    }

    func testPlanFieldsAreKeptWithTheCopy() throws {
        let store = MemoryStore()
        let source = CountingSource([ClaudeCredential(
            accessToken: "a", expiresAt: start.addingTimeInterval(3600),
            subscriptionType: "max", rateLimitTier: "default_claude_max_20x"
        )])
        _ = try CachingClaudeCredentialProvider(source: source, store: store, now: { [start] in start }).credential()

        let relaunched = CachingClaudeCredentialProvider(source: CountingSource([]), store: store, now: { [start] in start })
        XCTAssertEqual(try relaunched.credential().planType, "max_20x")
    }

    func testExpiredCopyIsReplacedFromSource() throws {
        let clock = Clock(start)
        let source = CountingSource([
            ClaudeCredential(accessToken: "old", expiresAt: start.addingTimeInterval(3600)),
            ClaudeCredential(accessToken: "new", expiresAt: start.addingTimeInterval(9 * 3600)),
        ])
        let store = MemoryStore()
        let cache = CachingClaudeCredentialProvider(source: source, store: store, now: { clock.now })

        XCTAssertEqual(try cache.credential().accessToken, "old")
        clock.advance(2 * 3600)
        XCTAssertEqual(try cache.credential().accessToken, "new")
        XCTAssertEqual(source.reads, 2)
        XCTAssertEqual(store.saved?.accessToken, "new")
    }

    func testExpiredSourceIsNotReopenedOnEveryRefresh() throws {
        let clock = Clock(start)
        let expired = ClaudeCredential(accessToken: "dead", expiresAt: start.addingTimeInterval(-60))
        let source = CountingSource([expired, expired, expired])
        let store = MemoryStore()
        let cache = CachingClaudeCredentialProvider(source: source, store: store, now: { clock.now })

        for _ in 0..<3 {   // three refreshes inside the back-off
            XCTAssertTrue(try cache.credential().isExpired(now: clock.now))
            clock.advance(5 * 60)
        }
        XCTAssertEqual(source.reads, 1)
        XCTAssertNil(store.saved, "an expired token is never kept")

        clock.advance(CachingClaudeCredentialProvider.expiredSourceBackoff)
        _ = try cache.credential()
        XCTAssertEqual(source.reads, 2)
    }

    func testInvalidateClearsBothCopies() throws {
        let source = CountingSource([
            ClaudeCredential(accessToken: "a", expiresAt: start.addingTimeInterval(3600)),
            ClaudeCredential(accessToken: "b", expiresAt: start.addingTimeInterval(3600)),
        ])
        let store = MemoryStore()
        let cache = CachingClaudeCredentialProvider(source: source, store: store, now: { [start] in start })

        _ = try cache.credential()
        cache.invalidateCachedCredential()
        XCTAssertNil(store.saved)
        XCTAssertEqual(try cache.credential().accessToken, "b")
    }

    func testRejectedCopyIsReplacedAndRetriedOnce() async {
        let source = CountingSource([
            ClaudeCredential(accessToken: "revoked", expiresAt: nil),
            ClaudeCredential(accessToken: "current", expiresAt: nil),
        ])
        let cache = CachingClaudeCredentialProvider(source: source, store: MemoryStore())
        let client = TokenCheckingClient(valid: "current")
        let service = ClaudeUsageService(credentials: cache, client: client)

        let result = await service.usage(forceRefresh: true)
        XCTAssertNil(result.error)
        XCTAssertNotNil(result.usage)
        let tokens = await client.tokens
        XCTAssertEqual(tokens, ["revoked", "current"])
    }

    func testUnauthorizedWithTheSameTokenIsNotRetried() async {
        let same = ClaudeCredential(accessToken: "same", expiresAt: nil)
        let cache = CachingClaudeCredentialProvider(source: CountingSource([same, same]), store: MemoryStore())
        let client = TokenCheckingClient(valid: "other")
        let service = ClaudeUsageService(credentials: cache, client: client)

        let result = await service.usage(forceRefresh: true)
        XCTAssertEqual(result.error, .unauthorized)
        let tokens = await client.tokens
        XCTAssertEqual(tokens, ["same"])
    }

    func testClearingThroughTheProtocolForgetsTheKeptCopy() async throws {
        let store = MemoryStore()
        let cache = CachingClaudeCredentialProvider(
            source: CountingSource([ClaudeCredential(accessToken: "a", expiresAt: nil)]), store: store)
        _ = try cache.credential()
        XCTAssertNotNil(store.saved)

        // ClaudeCodeUsageProvider holds the service as the protocol type.
        let service: any ClaudeUsageServicing = ClaudeUsageService(credentials: cache, client: TokenCheckingClient(valid: "a"))
        await service.clearCredentialCache()
        XCTAssertNil(store.saved)
    }

    func testTurningTheCheckOffStopsAnInFlightRetry() async {
        let source = CountingSource([
            ClaudeCredential(accessToken: "revoked", expiresAt: nil),
            ClaudeCredential(accessToken: "current", expiresAt: nil),
        ])
        let store = MemoryStore()
        let cache = CachingClaudeCredentialProvider(source: source, store: store)
        let client = TurnsOffDuringRequestClient()
        let service = ClaudeUsageService(credentials: cache, client: client)
        await client.attach(service)

        let result = await service.usage(forceRefresh: true)
        XCTAssertNotNil(result.error)
        XCTAssertEqual(source.reads, 1, "Claude Code's item must not be read again once the check is off")
        XCTAssertNil(store.saved)
        let tokens = await client.tokens
        XCTAssertEqual(tokens, ["revoked"])
    }
}

private final class Clock: @unchecked Sendable {
    private(set) var now: Date
    init(_ now: Date) { self.now = now }
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

private final class CountingSource: ClaudeCredentialProviding, @unchecked Sendable {
    private var queue: [ClaudeCredential]
    private(set) var reads = 0
    init(_ queue: [ClaudeCredential]) { self.queue = queue }
    func accessToken() throws -> String { try credential().accessToken }
    func credential() throws -> ClaudeCredential {
        reads += 1
        guard !queue.isEmpty else { throw ClaudeCredentialError.notFound }
        return queue.count > 1 ? queue.removeFirst() : queue[0]
    }
}

private final class MemoryStore: ClaudeTokenCacheStoring, @unchecked Sendable {
    var saved: ClaudeCredential?
    func load() -> ClaudeCredential? { saved }
    func save(_ credential: ClaudeCredential) { saved = credential }
    func clear() { saved = nil }
}

private actor TokenCheckingClient: ClaudeUsageAPIClientProtocol {
    let valid: String
    private(set) var tokens: [String] = []
    init(valid: String) { self.valid = valid }

    func fetchUsage(accessToken: String) async throws -> ClaudeUsageResponse {
        tokens.append(accessToken)
        guard accessToken == valid else { throw ClaudeUsageError.unauthorized }
        return try JSONDecoder().decode(ClaudeUsageResponse.self, from: Data("{}".utf8))
    }
}

/// Answers 401, but first turns the usage check off — as if the user flipped the
/// setting while the request was on the wire.
private actor TurnsOffDuringRequestClient: ClaudeUsageAPIClientProtocol {
    private var service: ClaudeUsageService?
    private(set) var tokens: [String] = []
    func attach(_ service: ClaudeUsageService) { self.service = service }

    func fetchUsage(accessToken: String) async throws -> ClaudeUsageResponse {
        tokens.append(accessToken)
        await service?.clearCredentialCache()
        throw ClaudeUsageError.unauthorized
    }
}
