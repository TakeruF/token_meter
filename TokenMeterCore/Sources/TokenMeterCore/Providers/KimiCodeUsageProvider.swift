import Foundation

/// Kimi Code CLI, read from the agent transcripts under `~/.kimi-code/sessions`.
///
/// Kimi publishes no usage quota locally, so this provider reports token
/// measurements only — never a percentage or reset time. Each model call is
/// written as it completes (see `KimiCodeLogParser`), so usage lands mid-session.
public actor KimiCodeUsageProvider: UsageProvider {
    public nonisolated let id: UsageProviderID = .kimiCode
    public nonisolated let displayName = "Kimi Code"

    private let home: URL
    private let sessionsRoot: URL
    private let store: UsageStore
    private let parser = KimiCodeLogParser()
    private var watcher: DirectoryWatcher?
    private let maxFilesPerRefresh: Int

    private var lastModel: String?

    public init(
        home: URL = TokenMeterPaths.kimiCodeHome,
        sessionsRoot: URL = TokenMeterPaths.kimiCodeSessions,
        store: UsageStore,
        maxFilesPerRefresh: Int = 20
    ) {
        self.home = home
        self.sessionsRoot = sessionsRoot
        self.store = store
        self.maxFilesPerRefresh = maxFilesPerRefresh
    }

    /// `…/<session>/agents/<agent>/wire.jsonl` → (`<session>`, `<agent>`).
    static func identifiers(from wireFile: URL) -> (session: String, agent: String) {
        let agentDir = wireFile.deletingLastPathComponent()
        let sessionDir = agentDir.deletingLastPathComponent().deletingLastPathComponent()
        return (sessionDir.lastPathComponent, agentDir.lastPathComponent)
    }

    public func checkAvailability() async -> ProviderAvailability {
        let fm = FileManager.default

        guard fm.fileExists(atPath: home.path) else {
            return .notInstalled(detail: "\(home.path) not found")
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sessionsRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return .noData(detail: "No Kimi Code sessions in \(sessionsRoot.path)")
        }
        guard fm.isReadableFile(atPath: sessionsRoot.path) else {
            return .permissionDenied(path: sessionsRoot.path)
        }
        guard !TokenMeterPaths.kimiCodeWireFiles(in: sessionsRoot, limit: 1).isEmpty else {
            return .noData(detail: "No Kimi Code session logs yet")
        }
        return .available(detail: "Kimi Code session logs — token counts only", hasQuota: false)
    }

    public func fetchCurrentUsage(forceRefresh: Bool = false) async throws -> UsageSnapshot {
        switch await checkAvailability() {
        case .notInstalled(let d): throw UsageProviderError.sourceNotFound(d)
        case .notLoggedIn(let d): throw UsageProviderError.sourceNotFound(d)
        case .permissionDenied(let p): throw UsageProviderError.permissionDenied(p)
        case .noData: throw UsageProviderError.noDataYet
        case .available: break
        }

        // Newest first for freshness. Older transcripts are added only when they
        // hold bytes not yet read — never imported, or written to after their last
        // read while more than `maxFilesPerRefresh` others were busier.
        let allFiles = TokenMeterPaths.kimiCodeWireFiles(in: sessionsRoot)
        let recentFiles = Array(allFiles.prefix(maxFilesPerRefresh))
        let olderUnread = allFiles.dropFirst(recentFiles.count).filter { hasUnreadBytes($0) }

        for file in (recentFiles + olderUnread).reversed() {   // oldest -> newest
            if Task.isCancelled { break }

            let path = file.path
            let read: IncrementalReadResult
            do {
                read = try JSONLReader.readNewLines(at: path, from: store.cursor(forPath: path))
            } catch {
                continue
            }
            guard !read.lines.isEmpty else {
                if read.didReset { try store.setCursor(path: path, offset: read.newOffset) }
                continue
            }

            let ids = Self.identifiers(from: file)
            let result = parser.parse(lines: read.lines, sessionID: ids.session, agentID: ids.agent)
            if !result.events.isEmpty {
                try store.insert(events: result.events)
            }
            try store.setCursor(path: path, offset: read.newOffset)
            if let m = result.latestModel { lastModel = m }
        }

        let aggregator = UsageAggregator()
        let startOfToday = aggregator.startOfDay(Date())
        let todayEvents = try store.events(provider: .kimiCode, since: startOfToday)
        let today = aggregator.todayTotals(todayEvents, provider: .kimiCode)

        if lastModel == nil {
            lastModel = store.latestModel(provider: .kimiCode)
        }

        return UsageSnapshot(
            provider: .kimiCode,
            timestamp: Date(),
            modelName: lastModel,
            inputTokens: today?.inputTokens,
            cachedInputTokens: today?.cachedInputTokens,
            cacheCreationTokens: today?.cacheCreationTokens,
            outputTokens: today?.outputTokens,
            reasoningTokens: nil,           // Kimi does not split out reasoning tokens
            totalTokens: today?.totalTokens,
            source: .localLog
        )
    }

    /// True when the file's size differs from its cursor: new lines, never read,
    /// or rewritten shorter (the reader resets those).
    private func hasUnreadBytes(_ file: URL) -> Bool {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return false }
        return store.cursor(forPath: file.path) != UInt64(size)
    }

    public func startMonitoring(onChange: @escaping @Sendable () -> Void) async throws {
        guard watcher == nil else { return }
        let w = DirectoryWatcher(paths: [sessionsRoot.path], debounce: 3.0, onChange: onChange)
        w.start()
        watcher = w
    }

    public func stopMonitoring() async {
        watcher?.stop()
        watcher = nil
    }
}
