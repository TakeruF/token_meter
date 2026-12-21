import Foundation

/// One of the provider-reported quota windows, named so a notification can say
/// which limit it is talking about.
public enum QuotaWindowKind: String, Sendable, CaseIterable {
    case short
    case weekly
    case sonnetWeekly
    case codexSparkShort
    case codexSparkWeekly
    case partnerModelsShort
    case partnerModelsWeekly

    /// Localization key naming this window, matching the UI's own row titles.
    public var label: String {
        switch self {
        case .short: return "5-hour"
        case .weekly: return "Weekly"
        case .sonnetWeekly: return "Sonnet weekly"
        case .codexSparkShort: return "Codex Spark 5-hour"
        case .codexSparkWeekly: return "Codex Spark weekly"
        case .partnerModelsShort: return "Claude & GPT 5-hour"
        case .partnerModelsWeekly: return "Claude & GPT weekly"
        }
    }

    /// The label as one provider's UI shows it. Antigravity's main windows belong to
    /// its Gemini group, so they are named for it next to the Claude & GPT group.
    public func label(for provider: UsageProviderID) -> String {
        switch (provider, self) {
        case (.antigravityCli, .short): return "Gemini 5-hour"
        case (.antigravityCli, .weekly): return "Gemini weekly"
        default: return label
        }
    }
}

public extension UsageSnapshot {
    /// The reported quota window of a given kind, if the provider published one.
    func window(_ kind: QuotaWindowKind) -> UsageWindow? {
        switch kind {
        case .short: return shortWindow
        case .weekly: return weeklyWindow
        case .sonnetWeekly: return sonnetWeeklyWindow
        case .codexSparkShort: return sparkShortWindow
        case .codexSparkWeekly: return sparkWeeklyWindow
        case .partnerModelsShort: return partnerModelsShortWindow
        case .partnerModelsWeekly: return partnerModelsWeeklyWindow
        }
    }

    /// The quota windows that rolled over between `previous` and this snapshot — a
    /// window whose remaining share jumped back up by more than `minimumJump`.
    ///
    /// Each window is compared against *its own* previous value. Reading
    /// `primaryWindow` instead compares whichever window happened to be tightest at
    /// each refresh, and those need not be the same window: once a 5-hour window
    /// rolls over (20% -> 100%), the weekly window at 95% becomes the tightest, so
    /// the jump from 20% to 95% gets read — and announced — as the *weekly* limit
    /// resetting, when the weekly limit did not move at all.
    func windowsThatReset(since previous: UsageSnapshot?, minimumJump: Double = 0.05) -> [QuotaWindowKind] {
        guard let previous else { return [] }
        return QuotaWindowKind.allCases.filter { kind in
            guard let current = window(kind),
                  let prior = previous.window(kind),
                  let now = current.remainingRatio,
                  let before = prior.remainingRatio,
                  now > before + minimumJump else { return false }

            // A larger remaining percentage alone is not evidence of a rollover:
            // a stale record from a different session can be higher while retaining
            // the very same reset deadline. When Codex supplies both deadlines, a
            // genuine new cycle must move the deadline forward.
            if let currentReset = current.resetsAt, let priorReset = prior.resetsAt {
                return currentReset > priorReset
            }
            return true
        }
    }
}
