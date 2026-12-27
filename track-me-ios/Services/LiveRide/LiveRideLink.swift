import Foundation

/// A Live ride link, read (SCOPE_1.9.8 §14). The twin of Android's `LiveRideDeepLink` (#88).
struct LiveRideDeepLink: Equatable, Sendable {
    var sessionId: String?
    var inviteToken: String?
    var joinCode: String?
    var isLegacyGroupLink = false

    /// Anyone with the session can watch the host.
    var canWatch: Bool { !(sessionId ?? "").isEmpty }
    /// Joining needs the group invite: the token from the `#fragment`, or a join code.
    var canJoin: Bool { !(inviteToken ?? "").isEmpty || !(joinCode ?? "").isEmpty }
}

/// Reads and builds Live ride links, as Android's `LiveRideLink` does.
///
/// Accepts:
/// - `https://trackme.shvms.in/live/<sessionId>#<inviteToken>`: Watch and Join.
/// - `https://trackme.shvms.in/live/<sessionId>`: Watch only.
/// - `trackme://live/<sessionId>` (with the token from a push or share extra) and
///   `trackme://live?sessionId=<id>`.
/// - Old group invites, `https://trackme.shvms.in/g#<token>` and `trackme://group?...`: Join (§14
///   "Old links keep working").
/// - The `live_share_started` push, which never carries a token: Watch only.
///
/// **The invite token travels only in the `#fragment`** (browsers never send it to the server) or
/// in an app-to-app extra, never in the path or the query. A malformed fragment is ignored, so
/// Watch still works.
enum LiveRideLink {
    static func parse(
        urlString: String?,
        extraToken: String? = nil,
        extraCode: String? = nil,
        extraSessionId: String? = nil,
        extraType: String? = nil,
        extraShareUrl: String? = nil
    ) -> LiveRideDeepLink? {
        let url = urlString.flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }

        if case .session(let sessionId)? = LiveShareLink.parse(urlString: urlString, extraSessionId: extraSessionId,
                                                                extraType: extraType, extraShareUrl: extraShareUrl) {
            let fragment = [url?.fragment, extraShareUrl.flatMap { URL(string: $0)?.fragment }]
                .compactMap { $0 }.first { !$0.isEmpty }
            let token = [extraToken, fragment].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { isValidToken($0) })
            let queryCode: String? = url.flatMap { queryValue($0, names: ["c", "code"]) }
            let code: String? = queryCode ?? extraCode
            return LiveRideDeepLink(sessionId: sessionId, inviteToken: token, joinCode: GroupCrypto.normalizeJoinCode(code))
        }

        if let url, let legacy = parseLegacyGroupInvite(url, extraToken: extraToken, extraCode: extraCode) {
            return legacy
        }
        return nil
    }

    static func buildShareURL(sessionId: String, inviteToken: String?, baseURL: String = APIConfig.baseURL) -> String {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        if let token = inviteToken?.trimmingCharacters(in: .whitespacesAndNewlines), isValidToken(token) {
            return "\(base)/live/\(sessionId)#\(token)"
        }
        return "\(base)/live/\(sessionId)"
    }

    /// TASK-468 "Let friends join" off (Product, 26 Dec 07:08): the same `/live/<sessionId>` link
    /// without its join token, so whoever opens it can only watch. Nil for a link with no session
    /// to watch (a legacy `/g/#<token>` invite).
    static func watchOnlyURL(from link: String) -> String? {
        guard var parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.path.hasPrefix("/live/"), parts.path.count > "/live/".count else { return nil }
        parts.fragment = nil
        parts.query = nil
        return parts.string
    }

    /// True for a session link with a join token (`/live/<sessionId>#<token>`). A watch-only
    /// session's own link (`/live/<sessionId>`, TASK-468 E1) has no joining to turn on.
    static func carriesJoinToken(_ link: String) -> Bool {
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.path.hasPrefix("/live/"), parts.path.count > "/live/".count else { return false }
        return !(parts.fragment ?? "").isEmpty || !(parts.query ?? "").isEmpty
    }

    /// A session link without a join token (`/live/<sessionId>`): "Let friends join" off, or a
    /// watch-only share (TASK-468 E1). A legacy `/g/#<token>` invite is not one.
    static func isWatchOnly(_ link: String) -> Bool {
        watchOnlyURL(from: link) != nil && !carriesJoinToken(link)
    }

    /// The link as the share board shows it: host and path, no scheme and no token
    /// ("trackme.shvms.in/live/8f3k2q").
    static func displayText(for link: String) -> String {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), let host = parts.host else { return trimmed }
        let path = parts.path == "/" ? "" : parts.path
        return host + path
    }

    /// An old-style group invite (`/g/#<token>`), as `GroupRideManager.inviteShareURL` shares it
    /// today. Used for a restored group with no live share; `parse` reads it back.
    static func legacyGroupInviteURL(token: String, baseURL: String = APIConfig.baseURL) -> String {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        return "\(base)/g/#\(token)"
    }

    /// The group relay's invite token: 22 characters of base64url (16 random bytes).
    static func isValidToken(_ token: String?) -> Bool {
        guard let token, token.count == 22 else { return false }
        return token.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_"
        }
    }

    private static func parseLegacyGroupInvite(_ url: URL, extraToken: String?, extraCode: String?) -> LiveRideDeepLink? {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let token: String?
        let code: String?
        if scheme == "trackme", host == "group" || url.path.hasPrefix("/group") {
            token = queryValue(url, names: ["t", "token"]) ?? extraToken
            code = queryValue(url, names: ["c", "code"]) ?? extraCode
        } else if ["https", "http"].contains(scheme), ["trackme.shvms.in", "www.trackme.shvms.in"].contains(host),
                  url.path == "/g" || url.path.hasPrefix("/g/") {
            token = url.fragment ?? extraToken
            code = queryValue(url, names: ["c", "code"]) ?? extraCode
        } else {
            return nil
        }
        let validToken = token.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { isValidToken($0) ? $0 : nil }
        let validCode = GroupCrypto.normalizeJoinCode(code)
        guard validToken != nil || validCode != nil else { return nil }
        return LiveRideDeepLink(sessionId: nil, inviteToken: validToken, joinCode: validCode, isLegacyGroupLink: true)
    }

    private static func queryValue(_ url: URL, names: [String]) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { names.contains($0.name) })?.value
            .flatMap { $0.isEmpty ? nil : $0 }
    }
}
