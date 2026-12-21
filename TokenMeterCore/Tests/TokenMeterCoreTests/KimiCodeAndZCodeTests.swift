import Foundation
import SQLite3
import XCTest
@testable import TokenMeterCore

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class KimiCodeTests: XCTestCase {
    private func record(model: String = "moonshot-cn/kimi-k3", input: Int, output: Int, cacheRead: Int = 0,
                        cacheWrite: Int = 0, scope: String = "turn", time: Int64) -> String {
        """
        {"type":"usage.record","model":"\(model)","usage":{"inputOther":\(input),"output":\(output),"inputCacheRead":\(cacheRead),"inputCacheCreation":\(cacheWrite)},"usageScope":"\(scope)","time":\(time)}
        """
    }

    func testParsesUsageRecordsAndIgnoresRepeatedCounts() {
        let lines = [
            #"{"type":"turn.prompt","text":"hi","time":1794292700000}"#,
            #"{"type":"step.end","usage":{"inputOther":25572,"output":26,"inputCacheRead":2816,"inputCacheCreation":0}}"#,
            #"{"type":"context.append_loop_event","event":{"type":"step.end","usage":{"inputOther":25572,"output":26}}}"#,
            record(model: "kimi-code/kimi-for-coding", input: 25_572, output: 26, cacheRead: 2_816, time: 1_794_292_705_888),
            record(input: 5_150, output: 1_525, cacheRead: 208_384, scope: "session", time: 1_794_292_800_000),
            #"{"type":"usage.record","usage":{"inputOther":0,"output":0},"time":1794292900000}"#,
            "not json but mentions \"usage.record\"",
        ]
        let result = KimiCodeLogParser().parse(lines: lines, sessionID: "session_a", agentID: "main")

        XCTAssertEqual(result.events.count, 2)   // compaction (session scope) counts too
        XCTAssertEqual(result.malformedLineCount, 1)
        let first = result.events[0]
        XCTAssertEqual(first.provider, .kimiCode)
        XCTAssertEqual(first.model, "kimi-code/kimi-for-coding")
        XCTAssertEqual(first.inputTokens, 25_572)
        XCTAssertEqual(first.cachedInputTokens, 2_816)
        XCTAssertEqual(first.outputTokens, 26)
        XCTAssertEqual(first.totalTokens, 25_572 + 2_816 + 26)
        XCTAssertEqual(first.workingTokens, 25_572 + 26)
        XCTAssertEqual(first.timestamp.timeIntervalSince1970, 1_794_292_705.888, accuracy: 0.001)
        XCTAssertEqual(result.latestModel, "moonshot-cn/kimi-k3")
    }

    func testEventIDsAreStableAndDistinct() {
        let a = record(input: 10, output: 1, time: 1_000)
        let b = record(input: 11, output: 1, time: 1_000)
        let parser = KimiCodeLogParser()
        let first = parser.parse(lines: [a, b], sessionID: "s", agentID: "main").events.map(\.id)
        let again = parser.parse(lines: [a, b], sessionID: "s", agentID: "main").events.map(\.id)
        let otherAgent = parser.parse(lines: [a], sessionID: "s", agentID: "agent-0").events.map(\.id)
        XCTAssertEqual(first, again)
        XCTAssertEqual(Set(first).count, 2)
        XCTAssertFalse(first.contains(otherAgent[0]))
    }

    func testProviderImportsEveryAgentIncrementally() async throws {
        let home = makeTempDirectory()
        let sessions = home.appendingPathComponent("sessions")
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        func wire(_ agent: String) throws -> URL {
            let dir = sessions.appendingPathComponent("wd_x/session_1/agents/\(agent)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("wire.jsonl")
        }
        let main = try wire("main")
        let sub = try wire("agent-0")
        try (record(input: 100, output: 10, time: now - 2_000) + "\n").write(to: main, atomically: true, encoding: .utf8)
        try (record(model: "moonshot-cn/kimi-k2.7-code", input: 50, output: 5, time: now - 1_000) + "\n")
            .write(to: sub, atomically: true, encoding: .utf8)

        let store = try makeTempStore()
        let provider = KimiCodeUsageProvider(home: home, sessionsRoot: sessions, store: store)
        guard case .available = await provider.checkAvailability() else { return XCTFail("expected available") }

        var snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 165)
        XCTAssertNil(snapshot.shortWindow)
        XCTAssertFalse(snapshot.hasQuotaInformation)

        // Appending one record adds only that record; re-reading adds nothing.
        let handle = try FileHandle(forWritingTo: main)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((record(input: 1, output: 1, time: now) + "\n").utf8))
        try handle.close()
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 167)
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 167)
        XCTAssertEqual(snapshot.modelName, "moonshot-cn/kimi-k3")
    }

    func testOlderTranscriptWithUnreadLinesIsStillImported() async throws {
        let home = makeTempDirectory()
        let sessions = home.appendingPathComponent("sessions")
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        func wire(_ session: String) throws -> URL {
            let dir = sessions.appendingPathComponent("wd_x/\(session)/agents/main")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("wire.jsonl")
        }
        let older = try wire("session_old")
        let newer = try wire("session_new")
        try (record(input: 100, output: 10, time: now - 3_000) + "\n").write(to: older, atomically: true, encoding: .utf8)
        try (record(input: 50, output: 5, time: now - 2_000) + "\n").write(to: newer, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: older.path)

        let store = try makeTempStore()
        let provider = KimiCodeUsageProvider(home: home, sessionsRoot: sessions, store: store, maxFilesPerRefresh: 1)
        var snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 165)

        // The older transcript gets a new record but stays outside the newest file.
        let handle = try FileHandle(forWritingTo: older)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((record(input: 7, output: 3, time: now - 1_000) + "\n").utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-30)], ofItemAtPath: older.path)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: newer.path)

        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 175)
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 175)
    }

    func testAvailabilityWithoutSessions() async throws {
        let store = try makeTempStore()
        let missing = makeTempDirectory().appendingPathComponent("absent")
        let provider = KimiCodeUsageProvider(home: missing, sessionsRoot: missing.appendingPathComponent("sessions"), store: store)
        guard case .notInstalled = await provider.checkAvailability() else { return XCTFail("expected notInstalled") }

        let home = makeTempDirectory()
        let empty = KimiCodeUsageProvider(home: home, sessionsRoot: home.appendingPathComponent("sessions"), store: store)
        guard case .noData = await empty.checkAvailability() else { return XCTFail("expected noData") }
    }
}

final class ZCodeTests: XCTestCase {
    private struct Request {
        var id: String
        var status = "completed"
        var model = "GLM-5.2"
        var started: Int64
        var completed: Int64?
        var input = 0, output = 0, reasoning = 0, cacheWrite = 0, cacheRead = 0
    }

    private func makeDatabase(at url: URL, _ requests: [Request]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE model_usage (
              id text primary key, session_id text not null, model_id text not null,
              status text not null, started_at integer not null, completed_at integer,
              input_tokens integer not null default 0, output_tokens integer not null default 0,
              reasoning_tokens integer not null default 0,
              cache_creation_input_tokens integer not null default 0,
              cache_read_input_tokens integer not null default 0);
            """, nil, nil, nil), SQLITE_OK)
        for r in requests { try insert(db, r) }
    }

    private func insert(_ db: OpaquePointer?, _ r: Request) throws {
        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO model_usage VALUES (?,?,?,?,?,?,?,?,?,?,?)", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, r.id, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, "sess_1", -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 3, r.model, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 4, r.status, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(stmt, 5, r.started)
        if let completed = r.completed { sqlite3_bind_int64(stmt, 6, completed) } else { sqlite3_bind_null(stmt, 6) }
        for (i, v) in [r.input, r.output, r.reasoning, r.cacheWrite, r.cacheRead].enumerated() {
            sqlite3_bind_int64(stmt, Int32(7 + i), Int64(v))
        }
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
    }

    private func append(_ r: Request, to url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        try insert(db, r)
    }

    func testParserSplitsCachedInputAndSkipsRunningRequests() throws {
        let dir = makeTempDirectory()
        let url = dir.appendingPathComponent("db.sqlite")
        try makeDatabase(at: url, [
            Request(id: "a", started: 1_000, completed: 2_000, input: 8_807, output: 80, reasoning: 12, cacheRead: 7_360),
            Request(id: "b", status: "running", started: 3_000, input: 999, output: 9),
            Request(id: "c", status: "error", started: 4_000, completed: 5_000, input: 100, output: 0),
            Request(id: "d", status: "cancelled", started: 6_000, completed: 7_000),
        ])

        let result = try ZCodeUsageParser().parse(databaseAt: url, sinceMillis: 0)
        XCTAssertEqual(result.events.map(\.id), ["zcode|a", "zcode|c"])
        let a = result.events[0]
        XCTAssertEqual(a.provider, .zcode)
        XCTAssertEqual(a.model, "GLM-5.2")
        XCTAssertEqual(a.inputTokens, 8_807 - 7_360)
        XCTAssertEqual(a.cachedInputTokens, 7_360)
        XCTAssertEqual(a.outputTokens, 80)
        XCTAssertEqual(a.reasoningTokens, 12)
        XCTAssertEqual(a.totalTokens, 8_887)
        XCTAssertEqual(a.workingTokens, 8_887 - 7_360)
        XCTAssertEqual(a.timestamp.timeIntervalSince1970, 2, accuracy: 0.001)
        XCTAssertEqual(result.latestMillis, 7_000)

        // Opening read-only leaves no side files behind.
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names, ["db.sqlite"])
    }

    func testProviderImportsNewRequestsOnce() async throws {
        let home = makeTempDirectory()
        let dbDir = home.appendingPathComponent("cli/db")
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        let url = dbDir.appendingPathComponent("db.sqlite")
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        try makeDatabase(at: url, [
            Request(id: "a", started: now - 5_000, completed: now - 4_000, input: 1_000, output: 100, cacheRead: 600),
        ])

        let store = try makeTempStore()
        let provider = ZCodeUsageProvider(home: home, database: url, store: store)
        guard case .available = await provider.checkAvailability() else { return XCTFail("expected available") }

        var snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 1_100)
        XCTAssertEqual(snapshot.cachedInputTokens, 600)
        XCTAssertFalse(snapshot.hasQuotaInformation)

        // A request that finished slightly earlier than the cursor still lands.
        try append(Request(id: "b", started: now - 6_000, completed: now - 4_500, input: 10, output: 1), to: url)
        // Force the modification stamp to move even on coarse file systems.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 1_111)
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 1_111)
        XCTAssertEqual(snapshot.modelName, "GLM-5.2")
    }

    func testHistoryIsRebuiltAfterDeletingAllData() async throws {
        let home = makeTempDirectory()
        let dbDir = home.appendingPathComponent("cli/db")
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        let url = dbDir.appendingPathComponent("db.sqlite")
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        try makeDatabase(at: url, [
            Request(id: "a", started: now - 5_000, completed: now - 4_000, input: 1_000, output: 100),
        ])

        let store = try makeTempStore()
        let provider = ZCodeUsageProvider(home: home, database: url, store: store)
        var snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 1_100)

        // The database is unchanged, but its cursor is gone: read it again.
        try store.deleteAllData()
        snapshot = try await provider.fetchCurrentUsage()
        XCTAssertEqual(snapshot.totalTokens, 1_100)
    }

    func testAvailabilityWithoutDatabase() async throws {
        let store = try makeTempStore()
        let home = makeTempDirectory()
        let provider = ZCodeUsageProvider(home: home, database: home.appendingPathComponent("cli/db/db.sqlite"), store: store)
        guard case .noData = await provider.checkAvailability() else { return XCTFail("expected noData") }
    }
}
