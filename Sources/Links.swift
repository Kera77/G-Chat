import Foundation

/// Mely URL-ek maradnak az appban, és melyek mennek a rendszer böngészőjébe.
enum Links {
    static let internalDomains = ["google.com", "gstatic.com", "googleusercontent.com"]
    /// Csak ezek nyílnak az appban; minden más link (Docs, Drive, Meet, google.com is) a rendszer böngészőjébe megy.
    static let appHosts = ["chat.google.com", "mail.google.com", "accounts.google.com", "googleusercontent.com"]
    /// Céges SSO-szolgáltatók, amelyek a bejelentkezési folyamatban felugró ablakban nyílnak.
    static let ssoDomains = [
        "microsoftonline.com", "microsoft.com", "live.com", "windows.net",
        "okta.com", "oktapreview.com", "okta-emea.com", "onelogin.com",
        "duosecurity.com", "pingidentity.com", "pingone.com", "auth0.com", "jumpcloud.com",
    ]

    static func matches(_ url: URL, _ domains: [String]) -> Bool {
        guard let h = url.host?.lowercased() else { return false }
        return domains.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    static func isInApp(_ url: URL) -> Bool {
        matches(url, appHosts) || matches(url, ssoDomains)
    }

    static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    /// A Google link-átirányító (www.google.com/url?q=…) valódi célja; az üzenetekben kapott linkek így érkeznek.
    static func redirectTarget(_ url: URL) -> URL? {
        guard matches(url, ["google.com"]), url.path == "/url",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let raw = items.first(where: { $0.name == "q" || $0.name == "url" })?.value,
              let target = URL(string: raw), isWeb(target) else { return nil }
        return target
    }
}
