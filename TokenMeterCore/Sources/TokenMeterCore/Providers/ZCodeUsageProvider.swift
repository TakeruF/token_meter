import Foundation

/// ZCode (Z.ai's coding agent), read from its CLI database at
/// `~/.zcode/cli/db/db.sqlite`.
///
/// ZCode publishes no usage quota locally, so this provider reports token
/// measurements only — never a percentage or reset time. Every model request is
/// recorded as it finishes (see `ZCodeUsageParser`).
public actor ZCodeUsageProvider: UsageProvider {
    public nonisolated let id: UsageProviderID = .zcode
    public nonisolated let displayName = "ZCode"

    /// Requests can finish out of order (parallel sub-agents), so each read
    /// reaches this far behind the latest one already seen. Duplicates are ignored.
    static let lookbackMillis: Int64 = 60 * 60 * 1_000

    private let home: URL
    private let database: URL
    private let store: UsageStore
    private let parser = ZCodeUsageParser()
    private var watcher: DirectoryWatcher?

    private var lastModel: String?
    /// Modification time of the database and its WAL at the last full read.
    private var lastReadStamp: Date?

    public init(
        home: URL = TokenMeterPaths.zcodeHome,
        database: URL = TokenMeterPaths.zcodeDatabase,
        store: UsageStore
    ) {
        self.home = home
        self.database = database
        self.store = store
    }

    public func checkAvailability() async -> ProviderAvailability {
        let fm = FileManager.default

        guard fm.fileExists(atPath: home.path) else {
            return .notInstalled(detail: "\(home.path) not found")
        }
        guard fm.fileExists(atPath: database.path) else {
            return .noData(detail: "No ZCode usage database at \(database.path)")
        }
        guard fm.isReadableFile(atPath: database.path) else {
            return .permissionDenied(path: database.path)
        }
        return .available(detail: "ZCode usage database — token counts only", hasQuota: false)
    }

    private var databaseStamp: Date {
        func modified(_ path: String) -> Date {
            (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
        }
        return max(modified(database.path), modified(database.path + "-wal"))
    }

    public func fetchCurrentUsage(forceRefresh: Bool = false) async throws -> UsageSnapshot {
        switch await checkAvailability() {
        case .notInstalled(let d): throw UsageProviderError.sourceNotFound(d)
        case .notLoggedIn(let d): throw UsageProviderError.sourceNotFound(d)
        case .permissionDenied(let p): throw UsageProviderError.permissionDenied(p)
        case .noData: throw UsageProviderError.noDataYet
        case .available: break
        }

        // The cursor holds the latest request time (ms) imported so far. Read again
        // when the database changed, on a manual refresh, or when the cursor was
        // cleared (history deleted) — otherwise an unchanged database is skipped.
        let stamp = databaseStamp
        let path = database.path
        let cursor = Int64(clamping: store.cursor(forPath: path))
        if stamp != lastReadStamp || forceRefresh || cursor == 0 {
            let since = cursor > 0 ? max(0, cursor - Self.lookbackMillis) : 0
            do {
                let result = try parser.parse(databaseAt: database, sinceMillis: since)
                if !result.events.isEmpty {
                    try store.insert(events: result.events)
                }
                if let latest = result.latestMillis, latest > cursor {
                    try store.setCursor(path: path, offset: UInt64(latest))
                }
                if let m = result.latestModel { lastModel = m }
                lastReadStamp = stamp
            } catch {
                // Locked or mid-migration: keep what is stored; the stamp is left
                // behind, so the next refresh reads again.
            }
        }

        let aggregator = UsageAggregator()
        let startOfToday = aggregator.startOfDay(Date())
        let todayEvents = try store.events(provider: .zcode, since: startOfToday)
        let today = aggregator.todayTotals(todayEvents, provider: .zcode)

        if lastModel == nil {
            lastModel = store.latestModel(provider: .zcode)
        }

        return UsageSnapshot(
            provider: .zcode,
            timestamp: Date(),
            modelName: lastModel,
            inputTokens: today?.inputTokens,
            cachedInputTokens: today?.cachedInputTokens,
            cacheCreationTokens: today?.cacheCreationTokens,
            outputTokens: today?.outputTokens,
            reasoningTokens: today?.reasoningTokens,
            totalTokens: today?.totalTokens,
            source: .localLog
        )
    }

    public func startMonitoring(onChange: @escaping @Sendable () -> Void) async throws {
        guard watcher == nil else { return }
        let w = DirectoryWatcher(paths: [database.deletingLastPathComponent().path], debounce: 3.0, onChange: onChange)
        w.start()
        watcher = w
    }

    public func stopMonitoring() async {
        watcher?.stop()
        watcher = nil
    }
}
