import Darwin
import Foundation

public enum VaultError: LocalizedError, Equatable, Sendable {
    case vaultUnavailable
    case notFound
    case alreadyExists
    case symbolicLink
    case multipleLinks
    case notRegularFile
    case notDownloaded
    case tooLarge
    case imageTooLarge
    case permissionDenied
    case diskFull
    case unsupportedVolume
    case verificationFailed
    case coordinationFailed
    case system(Int32)

    public init(errno code: Int32) {
        self = switch code {
        case ENOENT, ENOTDIR: .notFound
        case EEXIST: .alreadyExists
        case ELOOP: .symbolicLink
        case EACCES, EPERM, EROFS: .permissionDenied
        case ENOSPC, EDQUOT: .diskFull
        case ENOTSUP: .unsupportedVolume
        case ENXIO, ENODEV: .vaultUnavailable
        default: .system(code)
        }
    }

    static var last: VaultError { VaultError(errno: errno) }

    public var errorDescription: String? { message }

    public var message: String {
        switch self {
        case .vaultUnavailable: "The vault folder isn't available."
        case .notFound: "The file is missing."
        case .alreadyExists: "A file with this name already exists."
        case .symbolicLink: "Margin doesn't write through symbolic links."
        case .multipleLinks: "This file has several hard links, so Margin won't replace it."
        case .notRegularFile: "This isn't a regular file."
        case .notDownloaded: "This file is in the cloud and isn't downloaded yet."
        case .tooLarge: NoteFormat.Unsupported.tooLarge.message
        case .imageTooLarge: "This image is larger than 50 MB."
        case .permissionDenied: "Margin doesn't have permission to change this file."
        case .diskFull: "The disk is full."
        case .unsupportedVolume: "This volume doesn't support safe file replacement."
        case .verificationFailed: "The saved file didn't match what was written."
        case .coordinationFailed: "Another app is using this file."
        case .system(let code): String(cString: strerror(code)).capitalizedFirst + "."
        }
    }

    /// Stable identifier for logs. It contains no path or text.
    public var code: String {
        if case .system(let code) = self { return "errno-\(code)" }
        return String(describing: self)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
