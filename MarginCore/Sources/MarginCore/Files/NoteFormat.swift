import CryptoKit
import Foundation

public struct Digest: Hashable, Sendable, Codable {
    public let hex: String

    public init(of data: Data) {
        hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// The byte-level conventions of a note: what has to be restored around the editable text when saving.
public struct NoteFormat: Equatable, Sendable, Codable {
    public enum Newline: String, Sendable, Codable {
        case lf = "\n"
        case crlf = "\r\n"
        case cr = "\r"
    }

    public enum Unsupported: LocalizedError, Equatable, Sendable {
        case tooLarge
        case binary
        case invalidEncoding
        case mixedNewlines

        public var errorDescription: String? { message }

        public var message: String {
            switch self {
            case .tooLarge: "This file is larger than 5 MB, so Margin opens it read-only."
            case .binary: "This file contains binary data, so Margin can't edit it."
            case .invalidEncoding: "This file isn't valid UTF-8, so Margin can't edit it."
            case .mixedNewlines: "This file mixes line-ending styles, so Margin opens it read-only."
            }
        }
    }

    public static let maximumBytes = 5 * 1024 * 1024
    public static let newFile = NoteFormat(hasBOM: false, newline: .lf)

    private static let bom = Data([0xEF, 0xBB, 0xBF])

    public let hasBOM: Bool
    public let newline: Newline

    public init(hasBOM: Bool, newline: Newline) {
        self.hasBOM = hasBOM
        self.newline = newline
    }

    /// Decodes bytes to text with LF line endings. Fails unless encoding the result gives back the same bytes.
    public static func decode(_ data: Data) throws(Unsupported) -> (text: String, format: NoteFormat) {
        if data.count > maximumBytes { throw .tooLarge }
        if data.contains(0) { throw .binary }
        let hasBOM = data.starts(with: bom)
        let body = hasBOM ? data.dropFirst(bom.count) : data[...]
        // Invalid sequences decode to U+FFFD, so comparing the bytes detects them.
        let raw = String(decoding: body, as: UTF8.self)
        guard raw.utf8.elementsEqual(body) else { throw .invalidEncoding }
        guard let newline = detectNewline(in: body) else { throw .mixedNewlines }

        let format = NoteFormat(hasBOM: hasBOM, newline: newline)
        let text = newline == .lf ? raw : raw.replacingOccurrences(of: newline.rawValue, with: "\n", options: .literal)
        guard format.encode(text) == data else { throw .invalidEncoding }
        return (text, format)
    }

    public func encode(_ text: String) -> Data {
        var body = Self.normalizingNewlines(text)
        if newline != .lf {
            body = body.replacingOccurrences(of: "\n", with: newline.rawValue, options: .literal)
        }
        var data = hasBOM ? Self.bom : Data()
        data.append(contentsOf: body.utf8)
        return data
    }

    public static func normalizingNewlines(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "\r")) else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
    }

    /// Returns nil when the file uses more than one line-ending style.
    private static func detectNewline(in body: Data) -> Newline? {
        var lf = false, crlf = false, cr = false
        var previousWasCR = false
        for byte in body {
            if byte == 0x0A {
                if previousWasCR { crlf = true } else { lf = true }
            } else if previousWasCR {
                cr = true
            }
            previousWasCR = byte == 0x0D
        }
        if previousWasCR { cr = true }
        switch (lf, crlf, cr) {
        case (_, false, false): return .lf
        case (false, true, false): return .crlf
        case (false, false, true): return .cr
        default: return nil
        }
    }
}
