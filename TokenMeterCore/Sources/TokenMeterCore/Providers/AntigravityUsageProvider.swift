import Foundation

/// Antigravity CLI (`agy`), read from
/// `~/.gemini/antigravity-cli/conversations/<conversation-id>.db`.
///
/// Every model call records its measured token usage in the conversation
/// database (see `AntigravityConversationParser`), so counts appear while a
/// conversation is still running. agy keeps its quota on Google's servers and
/// writes none of it locally; when the user turns the quota check on, it is read
/// from `agy usage --json` (see `AntigravityQuotaService`), the same way Claude's
/// plan usage comes from Anthropic only when that integration is on.
public actor AntigravityUsageProvider: UsageProvider {
    public nonisolated let id: UsageProviderID = .antigravityCli
    public nonisolated let displayName = "Antigravity"

    private let home: URL
    private let conversationsRoot: URL
    private let store: UsageStore
    private let parser = AntigravityConversationParser()
    private let quotaService: any AntigravityQuotaServicing
    private var watcher: DirectoryWatcher?
    private var quotaEnabled = false

    private var lastModel: String?

    public init(
        home: URL = TokenMeterPaths.antigravityHome,
        conversationsRoot: URL? = nil,
        store: UsageStore,
        quotaService: any AntigravityQuotaServicing = AntigravityQuotaService()
    ) {
        self.home = home
        self.conversationsRoot = conversationsRoot
            ?? home.appendingPathComponent("conversations", isDirectory: true)
        self.store = store
        self.quotaService = quotaService
    }

    public func setQuotaEnabled(_ enabled: Bool) {
        quotaEnabled = enabled
    }

    public func checkAvailability() async -> ProviderAvailability {
        let fm = FileManager.default

        // With the quota check on, the account quota is useful before agy has
        // saved a single conversation on this Mac.
        if quotaEnabled, await quotaService.isCommandAvailable() {
            return .available(detail: "Antigravity quota via agy usage; conversation history adds token counts", hasQuota: true)
        }

        guard fm.fileExists(atPath: home.path) else {
            return .notInstalled(detail: "\(home.path) not found")
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: conversationsRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return .noData(detail: "No Antigravity CLI conversations in \(conversationsRoot.path)")
        }
        guard fm.isReadableFile(atPath: conversationsRoot.path) else {
            return .permissionDenied(path: conversationsRoot.path)
        }
        guard !TokenMeterPaths.antigravityConversationFiles(in: conversationsRoot, limit: 1).isEmpty else {
            return .noData(detail: "No Antigravity CLI conversations yet")
        }
        return .available(detail: "Antigravity CLI conversation history — token counts only", hasQuota: false)
    }

    private var hasReadableConversations: Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: conversationsRoot.path, isDirectory: &isDir)
            && isDir.boolValue
            && fm.isReadableFile(atPath: conversationsRoot.path)
            && !TokenMeterPaths.antigravityConversationFiles(in: conversationsRoot, limit: 1).isEmpty
    }

    public func fetchCurrentUsage(forceRefresh: Bool = false) async throws -> UsageSnapshot {
        let hasConversations = hasReadableConversations
        if !hasConversations {
            switch await checkAvailability() {
            case .notInstalled(let d): throw UsageProviderError.sourceNotFound(d)
            case .notLoggedIn(let d): throw UsageProviderError.sourceNotFound(d)
            case .permissionDenied(let p): throw UsageProviderError.permissionDenied(p)
            case .noData: throw UsageProviderError.noDataYet
            case .available: break   // quota only
            }
        }

        // The cursor holds the modification time (ms) last read in full, so an
        // unchanged conversation is skipped without opening it. Re-reading one is
        // harmless: event ids are `agy|<conversation>|<step>` and inserts ignore
        // duplicates.
        let files = hasConversations ? TokenMeterPaths.antigravityConversationFiles(in: conversationsRoot) : []
        for file in files.reversed() {   // oldest -> newest
            if Task.isCancelled { break }

            let path = file.url.path
            let stamp = UInt64(max(0, file.modified.timeIntervalSince1970 * 1_000))
            guard stamp == 0 || store.cursor(forPath: path) != stamp else { continue }

            let conversationID = file.url.deletingPathExtension().lastPathComponent
            let result: AntigravityConversationParser.Result
            do {
                result = try parser.parse(databaseAt: file.url, conversationID: conversationID)
            } catch {
                continue   // locked or mid-write; the next refresh retries
            }

            if !result.events.isEmpty {
                try store.insert(events: result.events)
            }
            // A step still generating may not hold its final counts yet. Leave the
            // cursor behind so the next refresh reads this conversation again.
            if result.pendingSteps == 0 {
                try store.setCursor(path: path, offset: stamp)
            }
            if let m = result.latestModel { lastModel = m }
        }

        let aggregator = UsageAggregator()
        let now = Date()
        // A weekly window can start up to 7 days back, before the 7th calendar day.
        let since = min(aggregator.day(offsetFromToday: 6), now.addingTimeInterval(-7 * 86_400))
        let recentEvents = try store.events(provider: .antigravityCli, since: since)
        let startOfToday = aggregator.startOfDay(now)
        let todayEvents = recentEvents.filter { $0.timestamp >= startOfToday }
        let today = aggregator.todayTotals(todayEvents, provider: .antigravityCli)

        if lastModel == nil {
            lastModel = store.latestModel(provider: .antigravityCli)
        }

        let fetched = quotaEnabled
            ? await quotaService.quota(forceRefresh: forceRefresh)
            : .disabled
        // A window past its reset is spent; showing its old ratio would present
        // stale data as current.
        func live(_ window: UsageWindow?) -> UsageWindow? {
            guard let window else { return nil }
            if let resetsAt = window.resetsAt, resetsAt <= now { return nil }
            return window
        }
        let geminiShort = live(fetched.quota?.geminiShort)
        let geminiWeekly = live(fetched.quota?.geminiWeekly)

        // With Google's reset times the window edges are reported, so the tokens
        // inside them are a real count — of the Gemini models the windows cover.
        // Without them only a plain 7-day lookback is honest.
        let geminiEvents = recentEvents.filter { !AntigravityQuota.isPartnerModel($0.model) }
        let shortUsage = geminiShort.flatMap {
            aggregator.reportedWindowUsage(geminiEvents, provider: .antigravityCli, window: $0)
        }
        let weeklyUsage = geminiWeekly.flatMap {
            aggregator.reportedWindowUsage(geminiEvents, provider: .antigravityCli, window: $0)
        } ?? (geminiWeekly == nil
            ? aggregator.rollingWindowUsage(recentEvents, provider: .antigravityCli, days: 7, now: now)
            : nil)

        return UsageSnapshot(
            provider: .antigravityCli,
            timestamp: Date(),
            modelName: lastModel,
            inputTokens: today?.inputTokens,
            cachedInputTokens: today?.cachedInputTokens,
            cacheCreationTokens: today?.cacheCreationTokens,
            outputTokens: today?.outputTokens,
            reasoningTokens: today?.reasoningTokens,
            totalTokens: today?.totalTokens,
            shortWindow: geminiShort,
            weeklyWindow: geminiWeekly,
            partnerModelsShortWindow: live(fetched.quota?.partnerShort),
            partnerModelsWeeklyWindow: live(fetched.quota?.partnerWeekly),
            quotaUpdatedAt: fetched.fetchedAt,
            quotaIsCached: fetched.isCached,
            quotaErrorMessage: fetched.error?.errorDescription,
            quotaIntegrationEnabled: quotaEnabled,
            shortWindowUsage: shortUsage,
            weeklyWindowUsage: weeklyUsage,
            source: hasConversations ? .localLog : .command
        )
    }

    public func startMonitoring(onChange: @escaping @Sendable () -> Void) async throws {
        guard watcher == nil else { return }
        let w = DirectoryWatcher(paths: [conversationsRoot.path], debounce: 3.0, onChange: onChange)
        w.start()
        watcher = w
    }

    public func stopMonitoring() async {
        watcher?.stop()
        watcher = nil
    }
}
