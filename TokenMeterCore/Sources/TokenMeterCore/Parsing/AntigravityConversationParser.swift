import Foundation
import SQLite3

/// Reads token usage from one Antigravity CLI (`agy`) conversation database at
/// `~/.gemini/antigravity-cli/conversations/<conversation-id>.db`.
///
/// Each conversation is a SQLite file whose `steps` rows carry a protobuf
/// `metadata` blob. A step that called a model records the response's usage
/// there (field 9), so the counts are the provider's own measurements, not an
/// estimate:
///
/// | usage field | meaning                                   | mapped to             |
/// |-------------|-------------------------------------------|-----------------------|
/// | 1           | model enum                                | `model` (via names)   |
/// | 2           | input tokens, excluding the cached prefix | `inputTokens`         |
/// | 3           | output tokens (thinking + response)       | `outputTokens`        |
/// | 4           | cache-write tokens                        | `cacheCreationTokens` |
/// | 5           | cache-read tokens                         | `cachedInputTokens`   |
/// | 9           | thinking tokens (part of field 3)         | `reasoningTokens`     |
/// | 10          | response tokens (part of field 3)         |                       |
///
/// The four counts are disjoint, as with Claude Code, so `totalTokens` is their sum.
/// Model display names ("Gemini Neon (High)") are not on the step; they come from
/// the `gen_metadata` rows of the same database, keyed by the same model enum.
///
/// The database is opened read-only and never written. A database that agy is not
/// using has no `-wal` file, and SQLite cannot open such a file read-only without
/// creating a `-shm` beside it, so those are opened `immutable` instead.
public struct AntigravityConversationParser: Sendable {
    public struct Result: Sendable, Equatable {
        public var events: [UsageEvent]
        public var latestModel: String?
        /// Steps that carried usage but were still running. Their counts may not be
        /// final, so they are left for a later read.
        public var pendingSteps: Int
    }

    /// Step statuses observed while a step is still generating. Anything else
    /// (done, cancelled, failed) has spent its tokens for good.
    static let inProgressStatuses: Set<Int> = [1, 2]

    public init() {}

    public func parse(databaseAt url: URL, conversationID: String) throws -> Result {
        let db = try ReadOnlySQLite.open(url)
        defer { sqlite3_close_v2(db) }

        var names: [UInt64: String] = [:]
        try ReadOnlySQLite.query(db, "SELECT data FROM gen_metadata;") { stmt in
            guard let blob = ReadOnlySQLite.blob(stmt, 0) else { return }
            names.merge(Self.modelNames(fromGenerationMetadata: blob)) { current, _ in current }
        }

        var result = Result(events: [], latestModel: nil, pendingSteps: 0)
        try ReadOnlySQLite.query(db, "SELECT idx, status, metadata FROM steps ORDER BY idx;") { stmt in
            guard let metadata = ReadOnlySQLite.blob(stmt, 2) else { return }
            let index = Int(sqlite3_column_int64(stmt, 0))
            let status = Int(sqlite3_column_int64(stmt, 1))
            switch Self.step(index: index, status: status, metadata: metadata,
                             conversationID: conversationID, modelNames: names) {
            case .usage(let event):
                result.events.append(event)
                if let model = event.model { result.latestModel = model }
            case .pending:
                result.pendingSteps += 1
            case .none:
                break
            }
        }
        return result
    }

    enum StepOutcome: Equatable {
        case usage(UsageEvent)
        case pending
    }

    /// Decodes one `steps.metadata` blob. Steps without a usage record (tool calls,
    /// user input, …) return nil.
    static func step(
        index: Int,
        status: Int,
        metadata: [UInt8],
        conversationID: String,
        modelNames: [UInt64: String]
    ) -> StepOutcome? {
        guard let meta = ProtoMessage(metadata), let usage = meta.message(9) else { return nil }
        if inProgressStatuses.contains(status) { return .pending }

        let input = usage.int(2) ?? 0
        let cacheWrite = usage.int(4) ?? 0
        let cacheRead = usage.int(5) ?? 0
        let thinking = usage.int(9)
        let response = usage.int(10) ?? 0
        // Field 3 already includes thinking; fall back to the parts if it is absent.
        let output = max(usage.int(3) ?? 0, (thinking ?? 0) + response)
        let total = input + cacheRead + cacheWrite + output
        guard total > 0 else { return nil }

        let timestamp = date(meta.message(8)) ?? date(meta.message(1))
        guard let timestamp else { return nil }

        let model = usage.varint(1).flatMap { modelNames[$0] }
        return .usage(UsageEvent(
            id: "agy|\(conversationID)|\(index)",
            provider: .antigravityCli,
            timestamp: timestamp,
            model: model,
            sessionID: conversationID,
            inputTokens: input,
            cachedInputTokens: cacheRead,
            cacheCreationTokens: cacheWrite,
            outputTokens: output,
            reasoningTokens: thinking,
            totalTokens: total,
            source: .localLog
        ))
    }

    /// `gen_metadata.data` → `{ model enum: display name }`. The generation record
    /// (field 1) names the model by enum (field 3) and by display name (field 21),
    /// falling back to the model id (field 19).
    static func modelNames(fromGenerationMetadata blob: [UInt8]) -> [UInt64: String] {
        guard let root = ProtoMessage(blob) else { return [:] }
        var out: [UInt64: String] = [:]
        for generation in root.messages(1) {
            guard let enumValue = generation.varint(3) ?? generation.message(4)?.varint(1) else { continue }
            let name = generation.string(21) ?? generation.string(19)
            if let name, !name.isEmpty, out[enumValue] == nil {
                out[enumValue] = name
            }
        }
        return out
    }

    private static func date(_ message: ProtoMessage?) -> Date? {
        guard let seconds = message?.int(1), seconds > 0 else { return nil }
        let nanos = message?.int(2) ?? 0
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanos) / 1_000_000_000)
    }
}
