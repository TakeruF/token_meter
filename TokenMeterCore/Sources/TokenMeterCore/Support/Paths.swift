import Foundation

/// Every path this app is allowed to touch. Credential files are deliberately absent:
/// `~/.codex/auth.json` and `~/.claude.json` are never opened.
public enum TokenMeterPaths {
    public static let appGroupID = "group.com.tokenmeter.b97m43j5tt.shared"

    public static var home: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    // MARK: Claude Code

    public static var claudeHome: URL { home.appendingPathComponent(".claude", isDirectory: true) }
    public static var claudeProjects: URL { claudeHome.appendingPathComponent("projects", isDirectory: true) }

    // MARK: Codex

    public static var codexHome: URL { home.appendingPathComponent(".codex", isDirectory: true) }
    public static var codexSessions: URL { codexHome.appendingPathComponent("sessions", isDirectory: true) }
    /// Existence is checked to infer sign-in state. The file is never read.
    public static var codexAuthMarker: URL { codexHome.appendingPathComponent("auth.json") }

    // MARK: GitHub Copilot CLI

    public static var copilotHome: URL { home.appendingPathComponent(".copilot", isDirectory: true) }
    /// One directory per session, each holding an `events.jsonl` transcript.
    public static var copilotSessionState: URL { copilotHome.appendingPathComponent("session-state", isDirectory: true) }

    /// All `events.jsonl` transcripts under `~/.copilot/session-state/`, newest first.
    public static func copilotEventFiles(limit: Int? = nil) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: copilotSessionState,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var files: [(URL, Date)] = []
        for dir in entries {
            let events = dir.appendingPathComponent("events.jsonl")
            guard fm.fileExists(atPath: events.path) else { continue }
            let mod = (try? events.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            files.append((events, mod))
        }
        files.sort { $0.1 > $1.1 }
        let urls = files.map(\.0)
        if let limit { return Array(urls.prefix(limit)) }
        return urls
    }

    // MARK: Antigravity CLI (agy)

    public static var antigravityHome: URL {
        home.appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
    }
    /// One SQLite database per conversation. `oauth_creds.json` and the rest of
    /// `~/.gemini` are never opened.
    public static var antigravityConversations: URL {
        antigravityHome.appendingPathComponent("conversations", isDirectory: true)
    }

    /// `*.db` under `conversations`, newest first, each with the modification time
    /// of whichever of the database and its `-wal` file changed last — agy writes
    /// to the WAL while a conversation is open, leaving the `.db` itself untouched.
    public static func antigravityConversationFiles(
        in root: URL = antigravityConversations,
        limit: Int? = nil
    ) -> [(url: URL, modified: Date)] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        func modified(_ url: URL) -> Date? {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }

        var files: [(url: URL, modified: Date)] = []
        for url in entries where url.pathExtension == "db" {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let db = modified(url) ?? .distantPast
            let wal = modified(URL(fileURLWithPath: url.path + "-wal")) ?? .distantPast
            files.append((url, max(db, wal)))
        }
        files.sort { $0.modified > $1.modified }
        if let limit { return Array(files.prefix(limit)) }
        return files
    }

    // MARK: Kimi Code CLI

    /// `~/.kimi-code`. Its `credentials`, `oauth` and `server.token` are never opened.
    public static var kimiCodeHome: URL { home.appendingPathComponent(".kimi-code", isDirectory: true) }
    /// `sessions/<workspace>/<session>/agents/<agent>/wire.jsonl`, one transcript per agent.
    public static var kimiCodeSessions: URL { kimiCodeHome.appendingPathComponent("sessions", isDirectory: true) }

    /// Every agent transcript (`wire.jsonl`) under `sessions`, newest first.
    public static func kimiCodeWireFiles(in root: URL = kimiCodeSessions, limit: Int? = nil) -> [URL] {
        let fm = FileManager.default
        func children(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        }

        var files: [(URL, Date)] = []
        for workspace in children(root) {
            for session in children(workspace) {
                for agent in children(session.appendingPathComponent("agents", isDirectory: true)) {
                    let wire = agent.appendingPathComponent("wire.jsonl")
                    guard let values = try? wire.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                          values.isRegularFile == true else { continue }
                    files.append((wire, values.contentModificationDate ?? .distantPast))
                }
            }
        }
        files.sort { $0.1 > $1.1 }
        let urls = files.map(\.0)
        if let limit { return Array(urls.prefix(limit)) }
        return urls
    }

    // MARK: ZCode

    /// `~/.zcode`. Only the CLI's usage database below is read.
    public static var zcodeHome: URL { home.appendingPathComponent(".zcode", isDirectory: true) }
    /// SQLite database whose `model_usage` table records every model request.
    public static var zcodeDatabase: URL {
        zcodeHome.appendingPathComponent("cli", isDirectory: true)
            .appendingPathComponent("db", isDirectory: true)
            .appendingPathComponent("db.sqlite")
    }

    // MARK: App storage

    public static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TokenMeter", isDirectory: true)
    }

    public static var databaseURL: URL {
        applicationSupport.appendingPathComponent("history.sqlite")
    }

    /// All `*.jsonl` under a directory tree, newest first.
    public static func jsonlFiles(under root: URL, limit: Int? = nil) -> [URL] {
        let fm = FileManager.default
        guard let e = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var files: [(URL, Date)] = []
        for case let url as URL in e {
            guard url.pathExtension == "jsonl" else { continue }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            files.append((url, values?.contentModificationDate ?? .distantPast))
        }
        files.sort { $0.1 > $1.1 }
        let urls = files.map(\.0)
        if let limit { return Array(urls.prefix(limit)) }
        return urls
    }
}
