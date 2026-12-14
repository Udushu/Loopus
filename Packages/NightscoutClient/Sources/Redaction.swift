import Foundation

/// Removes credentials from anything that may be shown, logged or exported (spec §4, AGENTS.md).
/// Use it for every URL description and every error message that might contain a URL or a token.
public enum Redaction {
    public static let placeholder = "<redacted>"

    /// Query item names whose values are always hidden.
    static let sensitiveQueryNames: Set<String> = ["token", "secret", "api_secret", "access_token", "jwt"]

    /// A loggable form of `url`: no user info, no access token in the exchange path,
    /// no sensitive query values. The result is for display only and is not a valid URL.
    public static func url(_ url: URL?) -> String {
        guard let url else { return "<no url>" }
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return text(url.absoluteString)
        }
        var out = ""
        if let scheme = comps.scheme { out += scheme + "://" }
        out += comps.host ?? ""
        if let port = comps.port { out += ":\(port)" }
        out += redactedPath(comps.percentEncodedPath)
        if let items = comps.queryItems, !items.isEmpty {
            out += "?" + items.map { item in
                if sensitiveQueryNames.contains(item.name.lowercased()) {
                    return "\(item.name)=\(placeholder)"
                }
                return item.value.map { "\(item.name)=\($0)" } ?? item.name
            }.joined(separator: "&")
        }
        return text(out)
    }

    /// Scrubs free text: removes each known secret (and its percent-encoded form), the token segment
    /// of any exchange path, bearer tokens, JWT-shaped strings and sensitive query values.
    public static func text(_ input: String, secrets: [String] = []) -> String {
        var s = input
        for secret in secrets where !secret.isEmpty {
            s = s.replacingOccurrences(of: secret, with: placeholder)
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
               encoded != secret {
                s = s.replacingOccurrences(of: encoded, with: placeholder)
            }
        }
        s = replace(#"/api/v2/authorization/request/[^/\s?#"'<>]+"#, in: s) { _ in
            ReadOnlyRequestPolicy.tokenExchangePrefix + placeholder
        }
        s = replace(#"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]+"#, in: s) { _ in "Bearer " + placeholder }
        s = replace(#"eyJ[A-Za-z0-9_-]*\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*"#, in: s) { _ in placeholder }
        s = replace(#"(?i)\b(token|secret|api_secret|access_token|jwt)=[^&\s"'<>]+"#, in: s) { name in
            "\(name)=\(placeholder)"
        }
        return s
    }

    /// Only a short, alphabetic HTTP method name is echoed back; anything else is hidden.
    static func methodName(_ method: String) -> String {
        let ok = !method.isEmpty && method.count <= 10 && method.unicodeScalars.allSatisfy {
            CharacterSet.letters.contains($0)
        }
        return ok ? method : placeholder
    }

    private static func redactedPath(_ path: String) -> String {
        let marker = ReadOnlyRequestPolicy.tokenExchangePrefix
        guard let range = path.range(of: marker) else { return path }
        let rest = path[range.upperBound...]
        let tail = rest.firstIndex(of: "/").map { String(rest[$0...]) } ?? ""
        return String(path[..<range.upperBound]) + (rest.isEmpty ? "" : placeholder) + tail
    }

    /// Replaces every match of `pattern`. The closure receives the first capture group, if any.
    private static func replace(_ pattern: String, in input: String, with make: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let ns = NSString(string: input)
        var result = ""
        var last = 0
        for match in regex.matches(in: input, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let group = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
                ? ns.substring(with: match.range(at: 1)) : ""
            result += make(group)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }
}
