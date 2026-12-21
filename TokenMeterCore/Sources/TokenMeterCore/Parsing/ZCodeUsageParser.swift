import Foundation
import SQLite3

/// Reads token usage from ZCode's CLI database at `~/.zcode/cli/db/db.sqlite`.
///
/// ZCode records every model request in its `model_usage` table, with the
/// provider's own counts:
///
/// | column                        | meaning                                   | mapped to             |
/// |-------------------------------|-------------------------------------------|-----------------------|
/// | `input_tokens`                | all input, cached prefix included         | (split below)         |
/// | `cache_read_input_tokens`     | cache-read tokens (part of the input)     | `cachedInputTokens`   |
/// | `cache_creation_input_tokens` | cache-write tokens (part of the input)    | `cacheCreationTokens` |
/// | `output_tokens`               | output tokens, reasoning included         | `outputTokens`        |
/// | `reasoning_tokens`            | reasoning tokens (part of the output)     | `reasoningTokens`     |
///
/// `inputTokens` is stored as the uncached remainder, so the four stored counts
/// are disjoint as with Claude Code, and `totalTokens` is input plus output —
/// ZCode's own `computed_total_tokens`.
///
/// Requests still `running` may not hold final counts and are skipped; failed and
/// cancelled requests keep whatever tokens they spent. The row id is stable, so
/// re-reading a row is harmless.
public struct ZCodeUsageParser: Sendable {
    public struct Result: Sendable, Equatable {
        public var events: [UsageEvent] = []
        public var latestModel: String?
        /// The latest request time seen, in epoch milliseconds.
        public var latestMillis: Int64?
    }

    public init() {}

    /// Rows finished at or after `sinceMillis`, oldest first.
    public func parse(databaseAt url: URL, sinceMillis: Int64) throws -> Result {
        let db = try ReadOnlySQLite.open(url)
        defer { sqlite3_close_v2(db) }

        var result = Result()
        let sql = """
            SELECT id, session_id, model_id, status, started_at, completed_at,
                   input_tokens, output_tokens, reasoning_tokens,
                   cache_creation_input_tokens, cache_read_input_tokens
            FROM model_usage
            WHERE status != 'running' AND COALESCE(completed_at, started_at) >= ?
            ORDER BY COALESCE(completed_at, started_at);
            """
        try ReadOnlySQLite.query(db, sql, bindings: [sinceMillis]) { stmt in
            guard let row = Row(
                id: ReadOnlySQLite.text(stmt, 0),
                sessionID: ReadOnlySQLite.text(stmt, 1),
                model: ReadOnlySQLite.text(stmt, 2),
                startedAt: ReadOnlySQLite.int(stmt, 4),
                completedAt: ReadOnlySQLite.int(stmt, 5),
                input: ReadOnlySQLite.int(stmt, 6),
                output: ReadOnlySQLite.int(stmt, 7),
                reasoning: ReadOnlySQLite.int(stmt, 8),
                cacheWrite: ReadOnlySQLite.int(stmt, 9),
                cacheRead: ReadOnlySQLite.int(stmt, 10)
            ) else { return }
            result.latestMillis = max(result.latestMillis ?? 0, row.millis)
            guard let event = row.event else { return }
            result.events.append(event)
            if let model = event.model { result.latestModel = model }
        }
        return result
    }

    struct Row {
        let id: String
        let sessionID: String?
        let model: String?
        let millis: Int64
        let input: Int
        let output: Int
        let reasoning: Int
        let cacheWrite: Int
        let cacheRead: Int

        init?(
            id: String?, sessionID: String?, model: String?,
            startedAt: Int64?, completedAt: Int64?,
            input: Int64?, output: Int64?, reasoning: Int64?,
            cacheWrite: Int64?, cacheRead: Int64?
        ) {
            guard let id, !id.isEmpty, let millis = completedAt ?? startedAt, millis > 0 else { return nil }
            self.id = id
            self.sessionID = sessionID
            self.model = model.flatMap { $0.isEmpty ? nil : $0 }
            self.millis = millis
            self.input = Int(max(0, input ?? 0))
            self.output = Int(max(0, output ?? 0))
            self.reasoning = Int(max(0, reasoning ?? 0))
            self.cacheWrite = Int(max(0, cacheWrite ?? 0))
            self.cacheRead = Int(max(0, cacheRead ?? 0))
        }

        var event: UsageEvent? {
            let total = input + output
            guard total > 0 else { return nil }
            return UsageEvent(
                id: "zcode|\(id)",
                provider: .zcode,
                timestamp: Date(timeIntervalSince1970: TimeInterval(millis) / 1_000),
                model: model,
                sessionID: sessionID,
                inputTokens: max(0, input - cacheRead - cacheWrite),
                cachedInputTokens: min(cacheRead, input),
                cacheCreationTokens: cacheWrite,
                outputTokens: output,
                reasoningTokens: reasoning,
                totalTokens: total,
                source: .localLog
            )
        }
    }
}
