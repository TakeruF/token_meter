import Foundation
import SQLite3
import XCTest
@testable import TokenMeterCore

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Builds protobuf wire bytes the way agy lays out its step metadata.
private enum PB {
    static func varint(_ v: UInt64) -> [UInt8] {
        var v = v, out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }
    static func int(_ field: Int, _ value: Int) -> [UInt8] {
        varint(UInt64(field << 3)) + varint(UInt64(value))
    }
    static func bytes(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(UInt64(field << 3 | 2)) + varint(UInt64(payload.count)) + payload
    }
    static func string(_ field: Int, _ s: String) -> [UInt8] { bytes(field, Array(s.utf8)) }
    static func timestamp(_ field: Int, _ seconds: Int) -> [UInt8] {
        bytes(field, int(1, seconds) + int(2, 500_000_000))
    }

    static func usage(model: Int, input: Int, output: Int, cacheRead: Int, thinking: Int, response: Int) -> [UInt8] {
        int(1, model) + int(2, input) + int(3, output) + int(5, cacheRead) + int(6, 24)
            + string(7, "msg") + int(9, thinking) + int(10, response)
    }

    static func stepMetadata(created: Int, completed: Int?, usage: [UInt8]?) -> [UInt8] {
        var out = timestamp(1, created) + int(3, 2)
        if let completed { out += timestamp(8, completed) }
        if let usage { out += bytes(9, usage) }
        return out
    }

    static func generation(model: Int, id: String, displayName: String) -> [UInt8] {
        bytes(1, int(3, model) + bytes(4, int(1, model)) + string(19, id) + string(21, displayName))
    }
}

final class AntigravityParserTests: XCTestCase {
    private let created = 1_797_853_333        // 2026-12-21
    private let neon = 1532

    // MARK: Fixture

    private struct Step {
        var status: Int = 3
        var metadata: [UInt8]?
    }

    private func makeDatabase(
        in dir: URL,
        id: String = "conv-1",
        steps: [Step],
        generations: [[UInt8]] = []
    ) throws -> URL {
        let url = dir.appendingPathComponent("\(id).db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let schema = """
        CREATE TABLE steps (idx integer PRIMARY KEY, step_type integer NOT NULL DEFAULT 0,
            status integer NOT NULL DEFAULT 0, metadata blob, step_payload blob);
        CREATE TABLE gen_metadata (idx integer PRIMARY KEY, data blob, size integer NOT NULL DEFAULT 0);
        """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)

        func insert(_ sql: String, _ bind: (OpaquePointer?) -> Void) {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            bind(stmt)
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }
        for (i, step) in steps.enumerated() {
            insert("INSERT INTO steps (idx, step_type, status, metadata) VALUES (?, 15, ?, ?);") { stmt in
                sqlite3_bind_int(stmt, 1, Int32(i))
                sqlite3_bind_int(stmt, 2, Int32(step.status))
                if let m = step.metadata {
                    sqlite3_bind_blob(stmt, 3, m, Int32(m.count), SQLITE_TRANSIENT)
                } else {
                    sqlite3_bind_null(stmt, 3)
                }
            }
        }
        for (i, g) in generations.enumerated() {
            insert("INSERT INTO gen_metadata (idx, data) VALUES (?, ?);") { stmt in
                sqlite3_bind_int(stmt, 1, Int32(i))
                sqlite3_bind_blob(stmt, 2, g, Int32(g.count), SQLITE_TRANSIENT)
            }
        }
        return url
    }

    private func modelCall(at offset: Int, input: Int, output: Int, cacheRead: Int, thinking: Int) -> [UInt8] {
        PB.stepMetadata(
            created: created + offset,
            completed: created + offset + 3,
            usage: PB.usage(model: neon, input: input, output: output, cacheRead: cacheRead,
                            thinking: thinking, response: output - thinking)
        )
    }

    // MARK: Tests

    func testReadsMeasuredUsageFromModelSteps() throws {
        let dir = makeTempDirectory()
        let url = try makeDatabase(
            in: dir,
            steps: [
                Step(metadata: PB.stepMetadata(created: created, completed: nil, usage: nil)),   // user input
                Step(metadata: modelCall(at: 1, input: 17_854, output: 501, cacheRead: 0, thinking: 450)),
                Step(metadata: nil),                                                              // tool call
                Step(metadata: modelCall(at: 9, input: 3_595, output: 389, cacheRead: 15_590, thinking: 228)),
            ],
            generations: [PB.generation(model: neon, id: "gemini-4-neon", displayName: "Gemini Neon (High)")]
        )

        let result = try AntigravityConversationParser().parse(databaseAt: url, conversationID: "conv-1")

        XCTAssertEqual(result.events.count, 2)
        XCTAssertEqual(result.pendingSteps, 0)
        XCTAssertEqual(result.latestModel, "Gemini Neon (High)")

        let second = try XCTUnwrap(result.events.last)
        XCTAssertEqual(second.id, "agy|conv-1|3")
        XCTAssertEqual(second.provider, .antigravityCli)
        XCTAssertEqual(second.sessionID, "conv-1")
        XCTAssertEqual(second.inputTokens, 3_595)
        XCTAssertEqual(second.cachedInputTokens, 15_590)
        XCTAssertEqual(second.cacheCreationTokens, 0)
        XCTAssertEqual(second.outputTokens, 389)
        XCTAssertEqual(second.reasoningTokens, 228)
        // Disjoint counts: total is their sum, and working tokens drop the cache.
        XCTAssertEqual(second.totalTokens, 3_595 + 15_590 + 389)
        XCTAssertEqual(second.workingTokens, 3_595 + 389)
        // The completion time wins over the creation time.
        XCTAssertEqual(second.timestamp.timeIntervalSince1970, TimeInterval(created + 12) + 0.5, accuracy: 0.001)
    }

    func testRunningStepIsDeferredNotCounted() throws {
        let dir = makeTempDirectory()
        let url = try makeDatabase(in: dir, steps: [
            Step(metadata: modelCall(at: 0, input: 100, output: 10, cacheRead: 0, thinking: 0)),
            Step(status: 1, metadata: modelCall(at: 5, input: 200, output: 20, cacheRead: 0, thinking: 0)),
        ])

        let result = try AntigravityConversationParser().parse(databaseAt: url, conversationID: "conv-1")

        XCTAssertEqual(result.events.map(\.id), ["agy|conv-1|0"])
        XCTAssertEqual(result.pendingSteps, 1)
    }

    func testUnknownModelAndMalformedMetadataAreTolerated() throws {
        let dir = makeTempDirectory()
        let url = try makeDatabase(in: dir, steps: [
            Step(metadata: [0xFF, 0xFF, 0xFF]),                                     // truncated varint
            Step(metadata: modelCall(at: 0, input: 50, output: 5, cacheRead: 0, thinking: 0)),
        ])

        let result = try AntigravityConversationParser().parse(databaseAt: url, conversationID: "conv-1")

        XCTAssertEqual(result.events.count, 1)
        XCTAssertNil(result.events.first?.model)   // no gen_metadata names it
        XCTAssertNil(result.latestModel)
    }

    func testOutputFallsBackToThinkingPlusResponse() {
        let usage = PB.int(1, neon) + PB.int(2, 10) + PB.int(9, 7) + PB.int(10, 3)
        let metadata = PB.stepMetadata(created: created, completed: nil, usage: usage)

        let outcome = AntigravityConversationParser.step(
            index: 0, status: 3, metadata: metadata, conversationID: "c", modelNames: [:]
        )

        guard case .usage(let event) = outcome else { return XCTFail("expected usage") }
        XCTAssertEqual(event.outputTokens, 10)
        XCTAssertEqual(event.totalTokens, 20)
    }

    func testProtoMessageRejectsLengthPastEnd() {
        XCTAssertNil(ProtoMessage([0x0A, 0x05, 0x01]))   // field 1, len 5, 1 byte present
        XCTAssertNotNil(ProtoMessage([0x08, 0x96, 0x01]))
        XCTAssertEqual(ProtoMessage([0x08, 0x96, 0x01])?.int(1), 150)
    }

    // MARK: Provider

    func testProviderImportsOnceAndSkipsUnchangedConversations() async throws {
        let home = makeTempDirectory()
        let conversations = home.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        _ = try makeDatabase(in: conversations, id: "conv-a", steps: [
            Step(metadata: modelCall(at: 0, input: 100, output: 10, cacheRead: 40, thinking: 4)),
        ])

        let store = try makeTempStore()
        let provider = AntigravityUsageProvider(home: home, store: store)

        let availability = await provider.checkAvailability()
        XCTAssertTrue(availability.isAvailable)

        _ = try await provider.fetchCurrentUsage()
        _ = try await provider.fetchCurrentUsage()

        let events = try store.events(provider: .antigravityCli, since: .distantPast)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.totalTokens, 150)
        // The cursor is keyed by the enumerated path (temp dirs resolve through /private).
        let file = try XCTUnwrap(TokenMeterPaths.antigravityConversationFiles(in: conversations).first)
        XCTAssertNotEqual(store.cursor(forPath: file.url.path), 0)
        // Opening read-only must not leave SQLite side files in agy's directory.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: conversations.path)
        XCTAssertEqual(leftovers, ["conv-a.db"])
    }

    func testProviderReportsMissingInstall() async throws {
        let home = makeTempDirectory().appendingPathComponent("absent", isDirectory: true)
        let provider = AntigravityUsageProvider(home: home, store: try makeTempStore())

        guard case .notInstalled = await provider.checkAvailability() else {
            return XCTFail("expected notInstalled")
        }
    }
}
