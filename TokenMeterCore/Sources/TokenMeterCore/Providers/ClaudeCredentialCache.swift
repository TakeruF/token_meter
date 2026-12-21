import Foundation
import Security

/// Keeps a copy of Claude Code's OAuth **access token** so Token Meter does not have
/// to open Claude Code's Keychain item on every refresh.
///
/// Why: macOS ties a Keychain "Always Allow" to the exact build that clicked it, so
/// every Token Meter update — and every refresh after a one-time "Allow" — raised
/// the password dialog again. Claude Code's item is now read only when there is no
/// usable copy: the first time, after the copied token expires (Claude Code has
/// refreshed it by then), or when Anthropic rejects the copy.
///
/// The copy lives in a Keychain item that Token Meter itself creates, so reading
/// it never prompts. Only the access token, its expiry and the plan fields
/// (`subscriptionType`, `rateLimitTier`) are kept — never the refresh token — and Token Meter still never refreshes anything itself (rotating
/// the shared refresh token would sign Claude Code out).
public final class CachingClaudeCredentialProvider: ClaudeCredentialProviding, @unchecked Sendable {
    public static let shared = CachingClaudeCredentialProvider()

    /// After Claude Code's item yields an already-expired token, it is not opened
    /// again for this long: the token cannot change until Claude Code runs, and each
    /// open may cost the user a password dialog.
    static let expiredSourceBackoff: TimeInterval = 15 * 60

    private let source: any ClaudeCredentialProviding
    private let store: any ClaudeTokenCacheStoring
    private let now: @Sendable () -> Date
    private let lock = NSLock()

    private var memory: ClaudeCredential?
    private var expiredSourceReadAt: Date?

    public init(
        source: any ClaudeCredentialProviding = KeychainClaudeCredentialProvider(),
        store: any ClaudeTokenCacheStoring = KeychainClaudeTokenCacheStore(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.source = source
        self.store = store
        self.now = now
    }

    public func accessToken() throws -> String {
        try credential().accessToken
    }

    public func credential() throws -> ClaudeCredential {
        lock.lock()
        defer { lock.unlock() }
        let current = now()

        if let memory, !memory.isExpired(now: current) {
            return memory
        }
        if memory == nil, let stored = store.load(), !stored.isExpired(now: current) {
            memory = stored
            return stored
        }
        // Known-expired and recently re-read: Claude Code has not run since, so the
        // answer would be the same expired token.
        if let memory, let readAt = expiredSourceReadAt,
           current.timeIntervalSince(readAt) < Self.expiredSourceBackoff {
            return memory
        }

        let fresh = try source.credential()
        memory = fresh
        if fresh.isExpired(now: current) {
            expiredSourceReadAt = current
        } else {
            expiredSourceReadAt = nil
            store.save(fresh)
        }
        return fresh
    }

    /// Forgets the copy, so the next `credential()` reads Claude Code's item again.
    /// Called when Anthropic rejects the token, and when the user turns the Claude
    /// usage check off.
    public func invalidateCachedCredential() {
        lock.lock()
        defer { lock.unlock() }
        memory = nil
        expiredSourceReadAt = nil
        store.clear()
    }
}

// MARK: - Storage

public protocol ClaudeTokenCacheStoring: Sendable {
    func load() -> ClaudeCredential?
    func save(_ credential: ClaudeCredential)
    func clear()
}

/// Token Meter's own generic-password item. Every call fails rather than prompts:
/// if an old build's item cannot be read, the cache is simply empty and is
/// rewritten from Claude Code's item.
public struct KeychainClaudeTokenCacheStore: ClaudeTokenCacheStoring {
    public static let service = "com.tokenmeter.app.claude-access-token"
    static let account = "claude-code"

    private struct Payload: Codable {
        let accessToken: String
        let expiresAt: Date?
        // Optional so items written by older builds still decode.
        let subscriptionType: String?
        let rateLimitTier: String?
    }

    private let service: String

    public init(service: String = KeychainClaudeTokenCacheStore.service) {
        self.service = service
    }

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: Self.account,
            kSecUseAuthenticationUI: kSecUseAuthenticationUIFail,
        ]
    }

    public func load() -> ClaudeCredential? {
        var query = baseQuery
        query[kSecMatchLimit] = kSecMatchLimitOne
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              !payload.accessToken.isEmpty else { return nil }
        return ClaudeCredential(
            accessToken: payload.accessToken,
            expiresAt: payload.expiresAt,
            subscriptionType: payload.subscriptionType,
            rateLimitTier: payload.rateLimitTier
        )
    }

    public func save(_ credential: ClaudeCredential) {
        guard let data = try? JSONEncoder().encode(
            Payload(
                accessToken: credential.accessToken,
                expiresAt: credential.expiresAt,
                subscriptionType: credential.subscriptionType,
                rateLimitTier: credential.rateLimitTier
            )
        ) else { return }

        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return }
        if update != errSecItemNotFound {
            // Written by a build this one cannot update; replace it.
            SecItemDelete(baseQuery as CFDictionary)
        }
        var add = baseQuery
        add[kSecValueData] = data
        add[kSecAttrLabel] = "Token Meter — Claude usage access token"
        add[kSecAttrDescription] = "Copy of Claude Code's access token, used only to read plan usage"
        SecItemAdd(add as CFDictionary, nil)
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
