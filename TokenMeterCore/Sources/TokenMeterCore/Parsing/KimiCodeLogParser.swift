import Foundation

/// Parses Kimi Code CLI agent transcripts at
/// `~/.kimi-code/sessions/<workspace>/<session>/agents/<agent>/wire.jsonl`.
///
/// After every model call the CLI appends one `usage.record` line holding the
/// provider's own counts for that call:
///
/// ```json
/// {"type":"usage.record","model":"moonshot-cn/kimi-k3",
///  "usage":{"inputOther":25572,"output":26,"inputCacheRead":2816,"inputCacheCreation":0},
///  "usageScope":"turn","time":1794292705888}
/// ```
///
/// | field                | meaning                           | mapped to             |
/// |----------------------|-----------------------------------|-----------------------|
/// | `inputOther`         | input tokens outside the cache    | `inputTokens`         |
/// | `inputCacheRead`     | cache-read tokens                 | `cachedInputTokens`   |
/// | `inputCacheCreation` | cache-write tokens                | `cacheCreationTokens` |
/// | `output`             | output tokens                     | `outputTokens`        |
///
/// The four counts are disjoint, as with Claude Code, so `totalTokens` is their sum.
/// `usageScope` is `turn` for an agent-loop step and `session` for a context
/// compaction request; both are real model calls and both are counted. Each agent
/// (the main one and every sub-agent) writes its own transcript, so no call is
/// recorded twice. The same counts are repeated inside `step.end` and
/// `context.append_loop_event` lines; those are ignored.
///
/// A record carries no id of its own, so the event id combines the transcript's
/// session and agent, the record time, and a hash of the line — stable across
/// re-reads, which is all the store's duplicate check needs.
public struct KimiCodeLogParser: Sendable {
    public struct Result: Sendable, Equatable {
        public var events: [UsageEvent] = []
        public var latestModel: String?
        public var malformedLineCount = 0
    }

    public init() {}

    public func parse(lines: [String], sessionID: String, agentID: String) -> Result {
        var result = Result()
        for line in lines {
            // Transcripts are dominated by message content; decode only usage lines.
            guard line.contains("\"usage.record\"") else { continue }
            guard let data = line.data(using: .utf8),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                result.malformedLineCount += 1
                continue
            }
            guard let event = Self.event(from: root, line: line, sessionID: sessionID, agentID: agentID) else { continue }
            result.events.append(event)
            if let model = event.model { result.latestModel = model }
        }
        return result
    }

    static func event(from root: [String: Any], line: String, sessionID: String, agentID: String) -> UsageEvent? {
        guard root["type"] as? String == "usage.record",
              let usage = root["usage"] as? [String: Any],
              let millis = number(root["time"]), millis > 0 else { return nil }

        let input = number(usage["inputOther"]) ?? 0
        let cacheRead = number(usage["inputCacheRead"]) ?? 0
        let cacheWrite = number(usage["inputCacheCreation"]) ?? 0
        let output = number(usage["output"]) ?? 0
        let total = input + cacheRead + cacheWrite + output
        guard total > 0 else { return nil }

        let model = (root["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return UsageEvent(
            id: "kimi|\(sessionID)|\(agentID)|\(millis)|\(fnv1a(line))",
            provider: .kimiCode,
            timestamp: Date(timeIntervalSince1970: TimeInterval(millis) / 1_000),
            model: model,
            sessionID: sessionID,
            inputTokens: input,
            cachedInputTokens: cacheRead,
            cacheCreationTokens: cacheWrite,
            outputTokens: output,
            reasoningTokens: nil,   // Kimi folds thinking into `output` without a split
            totalTokens: total,
            source: .localLog
        )
    }

    private static func number(_ value: Any?) -> Int? {
        switch value {
        case let int as Int: return max(0, int)
        case let double as Double where double.isFinite: return max(0, Int(double))
        default: return nil
        }
    }

    /// 64-bit FNV-1a, written out because `Hasher` is seeded per process and so
    /// would not give the same id on the next launch.
    static func fnv1a(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
