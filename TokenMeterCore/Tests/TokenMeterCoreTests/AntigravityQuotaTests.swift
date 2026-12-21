import Foundation
import XCTest
@testable import TokenMeterCore

/// The shape `agy usage --json` printed on agy 1.6.1 (descriptions trimmed).
private let sampleJSON = """
{"conversation_id":"","status":"SUCCESS","response":"…","usage":{"input_tokens":0},
 "command":{"name":"usage","data":{"description":"…","groups":[
  {"name":"Gemini Models","buckets":[
    {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.9649333357810974,"reset_time":"2026-12-28T04:00:16Z"},
    {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.9101516604423523,"reset_time":"2026-12-21T16:16:15Z"}]},
  {"name":"Claude and GPT models","buckets":[
    {"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1},
    {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.25,"reset_time":"2026-12-21T15:00:00Z"}]}]}}}
"""

private final class FakeCommand: AntigravityUsageCommandRunning, @unchecked Sendable {
    var output: Result<Data, AntigravityQuotaError>
    private(set) var runs = 0
    init(_ output: Result<Data, AntigravityQuotaError>) { self.output = output }
    func isAvailable() -> Bool { true }
    func run() async throws -> Data {
        runs += 1
        return try output.get()
    }
}

private final class Clock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

final class AntigravityQuotaTests: XCTestCase {
    private let base = ISO8601DateFormatter().date(from: "2026-12-21T13:00:00Z")!

    func testParsesGeminiAndPartnerGroups() throws {
        let quota = try AntigravityQuota.parse(Data(sampleJSON.utf8))

        XCTAssertEqual(try XCTUnwrap(quota.geminiShort?.remainingRatio), 0.9101, accuracy: 0.0001)
        XCTAssertEqual(quota.geminiShort?.windowMinutes, 300)
        XCTAssertEqual(quota.geminiShort?.resetsAt, ISO8601DateFormatter().date(from: "2026-12-21T16:16:15Z"))
        XCTAssertEqual(try XCTUnwrap(quota.geminiWeekly?.usedRatio), 0.0351, accuracy: 0.0001)
        XCTAssertEqual(quota.geminiWeekly?.windowMinutes, 7 * 24 * 60)

        XCTAssertEqual(quota.partnerShort?.remainingRatio, 0.25)
        // An untouched window has no reset time yet; it must stay nil, not "now".
        XCTAssertEqual(quota.partnerWeekly?.remainingRatio, 1)
        XCTAssertNil(quota.partnerWeekly?.resetsAt)
    }

    func testRejectsFailureStatusAndUnknownShapes() {
        XCTAssertThrowsError(try AntigravityQuota.parse(Data(#"{"status":"ERROR"}"#.utf8))) {
            XCTAssertEqual($0 as? AntigravityQuotaError, .commandFailed)
        }
        XCTAssertThrowsError(try AntigravityQuota.parse(Data(#"{"status":"SUCCESS","command":{}}"#.utf8))) {
            XCTAssertEqual($0 as? AntigravityQuotaError, .invalidResponse)
        }
        XCTAssertThrowsError(try AntigravityQuota.parse(Data("not json".utf8)))
    }

    func testPartnerModelClassification() {
        XCTAssertTrue(AntigravityQuota.isPartnerModel("Claude Opus 5.5"))
        XCTAssertTrue(AntigravityQuota.isPartnerModel("GPT-6"))
        XCTAssertFalse(AntigravityQuota.isPartnerModel("Gemini Neon (High)"))
        XCTAssertFalse(AntigravityQuota.isPartnerModel(nil))
    }

    // MARK: Service

    private func makeService(_ command: FakeCommand, clock: Clock) -> AntigravityQuotaService {
        AntigravityQuotaService(command: command, refreshInterval: 300, minimumInterval: 30, now: { clock.now })
    }

    func testCachesWithinIntervalAndRefetchesAfterwards() async {
        let command = FakeCommand(.success(Data(sampleJSON.utf8)))
        let clock = Clock(base)
        let service = makeService(command, clock: clock)

        let first = await service.quota(forceRefresh: false)
        XCTAssertFalse(first.isCached)
        XCTAssertNotNil(first.quota)

        clock.now = base.addingTimeInterval(120)
        let second = await service.quota(forceRefresh: false)
        XCTAssertTrue(second.isCached)
        XCTAssertEqual(command.runs, 1)

        clock.now = base.addingTimeInterval(301)
        _ = await service.quota(forceRefresh: false)
        XCTAssertEqual(command.runs, 2)
    }

    func testForcedRefreshIsStillRateLimited() async {
        let command = FakeCommand(.success(Data(sampleJSON.utf8)))
        let clock = Clock(base)
        let service = makeService(command, clock: clock)

        _ = await service.quota(forceRefresh: true)
        clock.now = base.addingTimeInterval(10)
        _ = await service.quota(forceRefresh: true)
        XCTAssertEqual(command.runs, 1)

        clock.now = base.addingTimeInterval(31)
        _ = await service.quota(forceRefresh: true)
        XCTAssertEqual(command.runs, 2)
    }

    func testRefetchesOnceACachedWindowHasReset() async {
        let command = FakeCommand(.success(Data(sampleJSON.utf8)))
        // The partner 5-hour window in the sample resets at 15:00Z.
        let clock = Clock(ISO8601DateFormatter().date(from: "2026-12-21T14:58:00Z")!)
        let service = makeService(command, clock: clock)

        _ = await service.quota(forceRefresh: false)
        clock.now = ISO8601DateFormatter().date(from: "2026-12-21T15:00:30Z")!
        _ = await service.quota(forceRefresh: false)
        XCTAssertEqual(command.runs, 2)
    }

    func testFailureKeepsLastGoodReading() async {
        let command = FakeCommand(.success(Data(sampleJSON.utf8)))
        let clock = Clock(base)
        let service = makeService(command, clock: clock)
        _ = await service.quota(forceRefresh: false)

        command.output = .failure(.timedOut)
        clock.now = base.addingTimeInterval(400)
        let result = await service.quota(forceRefresh: false)

        XCTAssertEqual(result.error, .timedOut)
        XCTAssertTrue(result.isCached)
        XCTAssertNotNil(result.quota?.geminiShort)
    }

    // MARK: Provider

    private struct FixedQuota: AntigravityQuotaServicing {
        let result: AntigravityQuotaFetchResult
        func isCommandAvailable() async -> Bool { true }
        func quota(forceRefresh: Bool) async -> AntigravityQuotaFetchResult { result }
    }

    func testProviderReportsQuotaAndCountsGeminiTokensInsideTheWindow() async throws {
        let now = Date()
        let store = try makeTempStore()
        try store.insert(events: [
            makeEvent(id: "a", provider: .antigravityCli, at: now.addingTimeInterval(-3_600),
                      model: "Gemini Neon (High)", input: 100, output: 10),
            makeEvent(id: "b", provider: .antigravityCli, at: now.addingTimeInterval(-1_800),
                      model: "Claude Opus 5.5", input: 500, output: 50),
            makeEvent(id: "c", provider: .antigravityCli, at: now.addingTimeInterval(-6 * 3_600),
                      model: "Gemini Neon (High)", input: 7, output: 0),
        ])
        let quota = AntigravityQuota(
            geminiShort: UsageWindow(usedRatio: 0.4, remainingRatio: 0.6,
                                     resetsAt: now.addingTimeInterval(2 * 3_600), windowMinutes: 300),
            geminiWeekly: UsageWindow(usedRatio: 0.1, remainingRatio: 0.9,
                                      resetsAt: now.addingTimeInterval(3 * 86_400), windowMinutes: 10_080),
            partnerShort: UsageWindow(usedRatio: 0.5, remainingRatio: 0.5,
                                      resetsAt: now.addingTimeInterval(-60), windowMinutes: 300)   // already reset
        )
        let provider = AntigravityUsageProvider(
            home: makeTempDirectory(),
            store: store,
            quotaService: FixedQuota(result: .init(quota: quota, fetchedAt: now, isCached: false, error: nil))
        )
        await provider.setQuotaEnabled(true)

        let snapshot = try await provider.fetchCurrentUsage()

        XCTAssertEqual(snapshot.shortWindow?.remainingRatio, 0.6)
        XCTAssertEqual(snapshot.weeklyWindow?.remainingRatio, 0.9)
        XCTAssertNil(snapshot.partnerModelsShortWindow, "a window past its reset must not be shown")
        XCTAssertTrue(snapshot.quotaIntegrationEnabled)
        XCTAssertEqual(snapshot.source, .command)   // no conversations, quota only
        // The 5-hour window began 3h ago: only event "a" — "b" is a partner model.
        XCTAssertEqual(snapshot.shortWindowUsage?.tokens, 110)
        XCTAssertEqual(snapshot.shortWindowUsage?.boundary, .reported)
        XCTAssertEqual(snapshot.weeklyWindowUsage?.tokens, 117)
    }

    func testProviderWithoutQuotaFallsBackToRollingWeek() async throws {
        let store = try makeTempStore()
        try store.insert(events: [
            makeEvent(id: "a", provider: .antigravityCli, at: Date().addingTimeInterval(-60), input: 10, output: 1),
        ])
        let home = makeTempDirectory()
        let conversations = home.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: conversations.appendingPathComponent("x.db").path, contents: Data())
        let provider = AntigravityUsageProvider(
            home: home,
            store: store,
            quotaService: FixedQuota(result: .disabled)
        )

        let snapshot = try await provider.fetchCurrentUsage()

        XCTAssertNil(snapshot.shortWindow)
        XCTAssertNil(snapshot.shortWindowUsage)
        XCTAssertEqual(snapshot.weeklyWindowUsage?.boundary, .rolling)
        XCTAssertFalse(snapshot.quotaIntegrationEnabled)
    }

    // MARK: Presentation

    func testAntigravityWindowsAreNamedForTheGeminiGroup() {
        XCTAssertEqual(QuotaWindowKind.short.label(for: .antigravityCli), "Gemini 5-hour")
        XCTAssertEqual(QuotaWindowKind.weekly.label(for: .antigravityCli), "Gemini weekly")
        XCTAssertEqual(QuotaWindowKind.short.label(for: .codex), "5-hour")
        XCTAssertEqual(QuotaWindowKind.partnerModelsWeekly.label(for: .antigravityCli), "Claude & GPT weekly")
    }

    func testCompactWidgetsShowTheFirstTwoEnabledProviders() {
        func provider() -> SharedSnapshot.Provider {
            SharedSnapshot.Provider(displayName: "x")
        }
        let both = SharedSnapshot(updatedAt: Date(), claudeCode: provider(), codex: provider(), antigravityCli: provider())
        XCTAssertEqual(both.compactProviderIDs, [.claudeCode, .codex])

        let claudeAndAgy = SharedSnapshot(updatedAt: Date(), claudeCode: provider(), antigravityCli: provider())
        XCTAssertEqual(claudeAndAgy.compactProviderIDs, [.claudeCode, .antigravityCli])

        // A lone provider keeps a Claude/Codex companion slot, as before.
        let agyOnly = SharedSnapshot(updatedAt: Date(), antigravityCli: provider())
        XCTAssertEqual(agyOnly.compactProviderIDs, [.antigravityCli, .claudeCode])
    }
}
