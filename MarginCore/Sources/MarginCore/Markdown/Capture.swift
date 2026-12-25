import Foundation

/// Page details handed over from the Chrome extension through the clipboard. Everything in it is untrusted text.
public struct Capture: Equatable, Sendable {
    public enum Problem: LocalizedError, Equatable, Sendable {
        case notACapture
        case tooLarge
        case malformed
        case unsupportedURL

        public var errorDescription: String? { message }

        public var message: String {
            switch self {
            case .notACapture: "The clipboard doesn't hold a Margin capture. Use Copy Capture in Chrome first."
            case .tooLarge: "This capture is larger than 64 KB."
            case .malformed: "This capture is damaged. Copy it again in Chrome."
            case .unsupportedURL: "Only http and https links without a user name or password can be imported."
            }
        }
    }

    public static let prefix = "MARGIN_CAPTURE_V1"
    public static let maximumBytes = 64 * 1024

    public var title: String
    public var url: String
    public var selection: String

    public init(title: String, url: String, selection: String) {
        self.title = title
        self.url = url
        self.selection = selection
    }

    public static func parse(_ payload: String) throws(Problem) -> Capture {
        guard payload.hasPrefix(prefix + "\n") else { throw .notACapture }
        guard payload.utf8.count <= maximumBytes else { throw .tooLarge }
        let json = Data(payload.dropFirst(prefix.count + 1).utf8)
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              Set(object.keys) == ["title", "url", "selection"],
              let title = object["title"] as? String,
              let url = object["url"] as? String,
              let selection = object["selection"] as? String else { throw .malformed }
        return Capture(title: title, url: try validatedURL(url), selection: selection)
    }

    public static func validatedURL(_ string: String) throws(Problem) -> String {
        let hasForbidden = string.unicodeScalars.contains {
            $0.properties.generalCategory == .control || $0.properties.isWhitespace
        }
        guard !hasForbidden,
              let components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { throw .unsupportedURL }
        return string
    }

    /// Quote, blank line, then the source link.
    public func markdown() throws(Problem) -> String {
        let source = try Self.sourceLink(title: title, url: url)
        let quoted = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        return quoted.isEmpty ? source : MarkdownEditing.quote(quoted) + "\n\n" + source
    }

    public static func sourceLink(title: String, url: String) throws(Problem) -> String {
        let destination = try validatedURL(url)
        let label = singleLine(title)
        return "[\(escapeLabel(label.isEmpty ? destination : label))](\(encodeDestination(destination)))"
    }

    /// A file name based on the page title that passes the note name rules.
    public var suggestedTitle: String {
        let cleaned = Self.singleLine(title)
            .map { "/\\:*?\"<>|#^[]".contains($0) ? " " : String($0) }
            .joined()
            .split(separator: " ")
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    private static func singleLine(_ text: String) -> String {
        text.unicodeScalars
            .split { $0.properties.generalCategory == .control || $0.properties.isWhitespace }
            .map { String($0) }
            .joined(separator: " ")
    }

    private static func escapeLabel(_ text: String) -> String {
        text.map { "\\[]`*_<>".contains($0) ? "\\\($0)" : String($0) }.joined()
    }

    private static func encodeDestination(_ url: String) -> String {
        url.map { character in
            guard "()<>\\\"`".contains(character), let byte = character.asciiValue else { return String(character) }
            return String(format: "%%%02X", byte)
        }.joined()
    }
}
