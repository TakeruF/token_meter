import Foundation
import Testing
@testable import TokenMeterCore

struct ProviderMonitoringTests {
    @Test(arguments: [false, true])
    func logChangesDoNotFetchClaudeQuota(oauthEnabled: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tokenmeter-monitoring-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let projects = directory.appendingPathComponent("projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let quota = CountingQuotaService()
        let provider = ClaudeCodeUsageProvider(
            projectsRoot: projects,
            store: try UsageStore(path: directory.appendingPathComponent("history.sqlite").path),
            quotaService: quota
        )
        let changes = ChangeCounter()
        await provider.setOAuthUsageEnabled(oauthEnabled)
        try await provider.startMonitoring {
            Task { await changes.record() }
        }

        // Exercise the actual FSEvents callback. Only the monitor may decide to
        // refresh; a watcher must not read credentials before that decision.
        try Data("{}\n".utf8).write(to: projects.appendingPathComponent("session.jsonl"))
        let deadline = Date().addingTimeInterval(15)
        while await changes.count == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        await provider.stopMonitoring()

        #expect(await changes.count > 0, "The log change must reach the callback")
        #expect(await quota.callCount == 0, "Watching logs must not bypass provider selection")
    }

    @Test(arguments: [false, true])
    func disablingOAuthStopsQuotaFetchesUntilReenabled(forceRefresh: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tokenmeter-oauth-toggle-\(UUID().uuidString)", isDirectory: true)
        let projects = directory.appendingPathComponent("projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("{}\n".utf8).write(to: projects.appendingPathComponent("session.jsonl"))

        let quota = CountingQuotaService()
        let provider = ClaudeCodeUsageProvider(
            projectsRoot: projects,
            store: try UsageStore(path: directory.appendingPathComponent("history.sqlite").path),
            quotaService: quota
        )
        await provider.setOAuthUsageEnabled(true)
        _ = try await provider.fetchCurrentUsage(forceRefresh: forceRefresh)
        #expect(await quota.callCount == 1)

        await provider.setOAuthUsageEnabled(false)
        let disabled = try await provider.fetchCurrentUsage(forceRefresh: forceRefresh)
        #expect(await quota.callCount == 1)
        #expect(!disabled.quotaIntegrationEnabled)
        #expect(disabled.quotaError == nil)

        await provider.setOAuthUsageEnabled(true)
        let reenabled = try await provider.fetchCurrentUsage(forceRefresh: forceRefresh)
        #expect(await quota.callCount == 2)
        #expect(reenabled.quotaIntegrationEnabled)
    }
}

private actor ChangeCounter {
    private(set) var count = 0
    func record() { count += 1 }
}

private actor CountingQuotaService: ClaudeUsageServicing {
    private(set) var callCount = 0

    func usage(forceRefresh: Bool) async -> ClaudeUsageFetchResult {
        callCount += 1
        return ClaudeUsageFetchResult(usage: nil, fetchedAt: nil, isCached: false, error: nil)
    }
}
