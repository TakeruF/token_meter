import Foundation

// MARK: - Model

/// Antigravity's account quota as reported by `agy usage --json`.
///
/// agy splits its models into groups that each have a 5-hour and a weekly limit:
/// the Gemini models, and a second group for partner models ("Claude and GPT
/// models"). The ratios and reset times are Google's own figures; nothing here is
/// derived from local token counts.
public struct AntigravityQuota: Sendable, Equatable {
    public var geminiShort: UsageWindow?
    public var geminiWeekly: UsageWindow?
    public var partnerShort: UsageWindow?
    public var partnerWeekly: UsageWindow?

    public init(
        geminiShort: UsageWindow? = nil,
        geminiWeekly: UsageWindow? = nil,
        partnerShort: UsageWindow? = nil,
        partnerWeekly: UsageWindow? = nil
    ) {
        self.geminiShort = geminiShort
        self.geminiWeekly = geminiWeekly
        self.partnerShort = partnerShort
        self.partnerWeekly = partnerWeekly
    }

    public var hasAnyWindow: Bool {
        geminiShort != nil || geminiWeekly != nil || partnerShort != nil || partnerWeekly != nil
    }

    /// The earliest reset among the windows, after which a cached reading is stale.
    var earliestReset: Date? {
        [geminiShort, geminiWeekly, partnerShort, partnerWeekly]
            .compactMap { $0?.resetsAt }
            .min()
    }

    /// Whether a model counts against the partner group rather than the Gemini one.
    /// agy names models by display name ("Gemini Neon (High)", "Claude Opus 5.5").
    public static func isPartnerModel(_ model: String?) -> Bool {
        guard let model = model?.lowercased() else { return false }
        return model.hasPrefix("claude") || model.hasPrefix("gpt")
    }

    // MARK: Parsing

    private struct Envelope: Decodable {
        let status: String?
        let command: Command?
        struct Command: Decodable { let data: DataBody? }
        struct DataBody: Decodable { let groups: [Group]? }
        struct Group: Decodable {
            let name: String?
            let buckets: [Bucket]?
        }
        struct Bucket: Decodable {
            let id: String?
            let window: String?
            let remainingFraction: Double?
            let resetTime: String?

            enum CodingKeys: String, CodingKey {
                case id, window
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
            }
        }
    }

    /// Parses the JSON that `agy usage --json` prints.
    public static func parse(_ data: Data) throws -> AntigravityQuota {
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw AntigravityQuotaError.invalidResponse
        }
        if let status = envelope.status, status.uppercased() != "SUCCESS" {
            throw AntigravityQuotaError.commandFailed
        }
        let groups = envelope.command?.data?.groups ?? []

        func isGemini(_ group: Envelope.Group) -> Bool {
            if group.name?.lowercased().contains("gemini") == true { return true }
            return group.buckets?.contains { $0.id?.lowercased().hasPrefix("gemini") == true } == true
        }
        // The Gemini group leads; the first other group is the partner-model group.
        let geminiIndex = groups.firstIndex(where: isGemini) ?? (groups.isEmpty ? nil : 0)
        let partnerIndex = groups.indices.first { $0 != geminiIndex }

        var quota = AntigravityQuota()
        if let geminiIndex {
            let gemini = groups[geminiIndex]
            quota.geminiShort = window(in: gemini, kind: "5h")
            quota.geminiWeekly = window(in: gemini, kind: "weekly")
        }
        if let partnerIndex {
            let partner = groups[partnerIndex]
            quota.partnerShort = window(in: partner, kind: "5h")
            quota.partnerWeekly = window(in: partner, kind: "weekly")
        }
        guard quota.hasAnyWindow else { throw AntigravityQuotaError.invalidResponse }
        return quota
    }

    private static func window(in group: Envelope.Group, kind: String) -> UsageWindow? {
        guard let bucket = group.buckets?.first(where: { $0.window?.lowercased() == kind }),
              let remainingFraction = bucket.remainingFraction else { return nil }
        let remaining = min(1, max(0, remainingFraction))
        return UsageWindow(
            usedRatio: 1 - remaining,
            remainingRatio: remaining,
            resetsAt: bucket.resetTime.flatMap(parseDate),
            windowMinutes: kind == "5h" ? 5 * 60 : 7 * 24 * 60
        )
    }

    private static func parseDate(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let regular = ISO8601DateFormatter()
        regular.formatOptions = [.withInternetDateTime]
        return regular.date(from: value)
    }
}

// MARK: - Errors

public enum AntigravityQuotaError: Error, LocalizedError, Sendable, Equatable {
    case executableNotFound
    case timedOut
    case commandFailed
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .executableNotFound:
            return "Antigravity quota needs the agy command. Install Antigravity CLI, then refresh."
        case .timedOut:
            return "agy usage did not respond in time. The last successful value is still shown when available."
        case .commandFailed:
            return "agy usage could not read the quota. Run agy once to check that you are signed in, then refresh."
        case .invalidResponse:
            return "Antigravity quota data uses an unfamiliar format and cannot currently be displayed."
        }
    }
}

// MARK: - Running `agy usage`

public protocol AntigravityUsageCommandRunning: Sendable {
    /// Whether the `agy` executable can be found at all.
    func isAvailable() -> Bool
    /// The stdout of `agy usage --json`.
    func run() async throws -> Data
}

/// Runs `agy usage --json`.
///
/// - The environment is minimal and fixed (no inherited `PATH` additions), so agy
///   cannot launch helper tools such as configured MCP servers on our behalf;
///   `agy usage` itself needs none of them.
/// - stdout goes to a temporary file rather than a pipe, so a child process that
///   inherits the descriptor can never keep the read open.
/// - The process is terminated if it outruns `timeout`.
public struct AgyUsageCommand: AntigravityUsageCommandRunning {
    private let candidates: [URL]
    private let timeout: TimeInterval

    public init(candidates: [URL]? = nil, timeout: TimeInterval = 30) {
        self.candidates = candidates ?? Self.defaultCandidates()
        self.timeout = timeout
    }

    /// Where agy's installer and the usual package managers put the command. A GUI
    /// app does not inherit the login shell's `PATH`, so the common locations are
    /// listed explicitly.
    static func defaultCandidates() -> [URL] {
        let home = TokenMeterPaths.home
        var dirs = [
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ]
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        dirs += path.split(separator: ":").map(String.init)
        var seen = Set<String>()
        return dirs
            .filter { seen.insert($0).inserted }
            .map { URL(fileURLWithPath: $0).appendingPathComponent("agy") }
    }

    var executable: URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func isAvailable() -> Bool { executable != nil }

    public func run() async throws -> Data {
        guard let executable else { throw AntigravityQuotaError.executableNotFound }
        let timeout = self.timeout

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    continuation.resume(returning: try Self.runBlocking(executable, timeout: timeout))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func runBlocking(_ executable: URL, timeout: TimeInterval) throws -> Data {
        let fm = FileManager.default
        let output = fm.temporaryDirectory
            .appendingPathComponent("tokenmeter-agy-usage-\(UUID().uuidString).json")
        guard fm.createFile(atPath: output.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: output) else {
            throw AntigravityQuotaError.commandFailed
        }
        defer {
            try? handle.close()
            try? fm.removeItem(at: output)
        }

        let home = TokenMeterPaths.home.path
        var environment = [
            "HOME": home,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8",
        ]
        let inherited = ProcessInfo.processInfo.environment
        for key in ["USER", "LOGNAME", "TMPDIR"] {
            if let value = inherited[key] { environment[key] = value }
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = ["usage", "--json"]
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: home, isDirectory: true)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            throw AntigravityQuotaError.executableNotFound
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 2)
            }
            throw AntigravityQuotaError.timedOut
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw AntigravityQuotaError.commandFailed
        }
        return (try? Data(contentsOf: output)) ?? Data()
    }
}

// MARK: - Cached service

public struct AntigravityQuotaFetchResult: Sendable, Equatable {
    public let quota: AntigravityQuota?
    public let fetchedAt: Date?
    public let isCached: Bool
    public let error: AntigravityQuotaError?

    public init(quota: AntigravityQuota?, fetchedAt: Date?, isCached: Bool, error: AntigravityQuotaError?) {
        self.quota = quota
        self.fetchedAt = fetchedAt
        self.isCached = isCached
        self.error = error
    }

    public static let disabled = AntigravityQuotaFetchResult(quota: nil, fetchedAt: nil, isCached: false, error: nil)
}

public protocol AntigravityQuotaServicing: Sendable {
    func isCommandAvailable() async -> Bool
    func quota(forceRefresh: Bool) async -> AntigravityQuotaFetchResult
}

/// Caches `agy usage` for `refreshInterval` (it takes seconds and contacts Google),
/// coalesces concurrent requests, refetches once a cached window has reset, and
/// keeps the last good reading when a fetch fails.
public actor AntigravityQuotaService: AntigravityQuotaServicing {
    private let command: any AntigravityUsageCommandRunning
    private let refreshInterval: TimeInterval
    /// Even a manual refresh does not start agy more often than this.
    private let minimumInterval: TimeInterval
    private let now: @Sendable () -> Date

    private var cached: AntigravityQuota?
    private var cachedAt: Date?
    private var lastAttempt: Date?
    private var lastError: AntigravityQuotaError?
    private var inFlight: Task<AntigravityQuota, Error>?

    public init(
        command: any AntigravityUsageCommandRunning = AgyUsageCommand(),
        refreshInterval: TimeInterval = 5 * 60,
        minimumInterval: TimeInterval = 30,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.command = command
        self.refreshInterval = refreshInterval
        self.minimumInterval = minimumInterval
        self.now = now
    }

    public func isCommandAvailable() -> Bool { command.isAvailable() }

    public func quota(forceRefresh: Bool) async -> AntigravityQuotaFetchResult {
        let current = now()
        if let lastAttempt, current.timeIntervalSince(lastAttempt) < minimumInterval {
            return cachedResult(error: lastError)
        }
        if !forceRefresh, let cachedAt, current.timeIntervalSince(cachedAt) < refreshInterval,
           !(cached?.earliestReset.map { $0 <= current } ?? false) {
            return cachedResult(error: nil)
        }
        if let inFlight { return await result(of: inFlight) }

        lastAttempt = current
        let command = self.command
        let task = Task<AntigravityQuota, Error> {
            try AntigravityQuota.parse(try await command.run())
        }
        inFlight = task
        let result = await result(of: task)
        inFlight = nil
        return result
    }

    private func cachedResult(error: AntigravityQuotaError?) -> AntigravityQuotaFetchResult {
        AntigravityQuotaFetchResult(quota: cached, fetchedAt: cachedAt, isCached: cached != nil, error: error)
    }

    private func result(of task: Task<AntigravityQuota, Error>) async -> AntigravityQuotaFetchResult {
        do {
            let quota = try await task.value
            cached = quota
            cachedAt = now()
            lastError = nil
            return AntigravityQuotaFetchResult(quota: quota, fetchedAt: cachedAt, isCached: false, error: nil)
        } catch {
            lastError = (error as? AntigravityQuotaError) ?? .commandFailed
            return cachedResult(error: lastError)
        }
    }
}
