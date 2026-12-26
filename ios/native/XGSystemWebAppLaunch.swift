import Foundation

/// A one-use exception for the first WebKit request of a system Mini App.
/// The server registry contains the base URL only. Never log the launch fragment.
struct XGSystemWebAppLaunch {
    private var pending: String?

    static func matches(_ address: String, registered: String?) -> Bool {
        guard let registered, registered.hasPrefix("https://"),
              let parts = URLComponents(string: registered),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.percentEncodedQuery == nil, parts.fragment == nil,
              !parts.percentEncodedPath.isEmpty,
              !parts.percentEncodedPath.contains("%"),
              !parts.percentEncodedPath.contains("//"),
              !parts.percentEncodedPath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return false }
        return address.utf8.elementsEqual(registered.utf8)
    }

    mutating func prepare(_ url: URL, registered: String?) -> Bool {
        pending = nil
        let text = url.absoluteString
        guard let divider = text.firstIndex(of: "#"),
              Self.matches(String(text[..<divider]), registered: registered),
              text[divider...].hasPrefix("#tgWebAppData="),
              let first = text[divider...].dropFirst("#tgWebAppData=".count).first, first != "&"
        else { return false }
        pending = text
        return true
    }

    mutating func consume(_ url: URL?, mainFrame: Bool, initial: Bool, method: String?) -> Bool {
        defer { pending = nil }
        guard let pending, mainFrame, initial, method == "GET", let url else { return false }
        return url.absoluteString.utf8.elementsEqual(pending.utf8)
    }
}
