import Darwin
import Foundation

/// Owns a POSIX file descriptor and closes it once.
struct Descriptor: ~Copyable {
    let raw: Int32

    init(raw: Int32) throws(VaultError) {
        guard raw >= 0 else { throw .last }
        self.raw = raw
    }

    deinit { close(raw) }

    func status() throws(VaultError) -> stat {
        var info = stat()
        guard fstat(raw, &info) == 0 else { throw .last }
        return info
    }

    func openFolder(_ name: String) throws(VaultError) -> Descriptor {
        try Descriptor(raw: openat(raw, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
    }

    func openFile(_ name: String) throws(VaultError) -> Descriptor {
        // O_NONBLOCK keeps a FIFO with a .md name from hanging the open call.
        try Descriptor(raw: openat(raw, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
    }

    func createFile(_ name: String, mode: mode_t) throws(VaultError) -> Descriptor {
        try Descriptor(raw: openat(raw, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode))
    }

    func entryStatus(_ name: String) throws(VaultError) -> stat {
        var info = stat()
        guard fstatat(raw, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw .last }
        return info
    }

    func readAll(limit: Int) throws(VaultError) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(raw, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw .last
            }
            if count == 0 { return data }
            data.append(contentsOf: buffer[..<count])
            if data.count > limit { throw .tooLarge }
        }
    }

    func writeAll(_ data: Data) throws(VaultError) {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { bytes in
                write(raw, bytes.baseAddress! + offset, data.count - offset)
            }
            if written < 0 {
                if errno == EINTR { continue }
                throw .last
            }
            offset += written
        }
    }

    /// Asks the drive to flush its cache. Volumes without F_FULLFSYNC get a plain fsync.
    func flushToDisk() throws(VaultError) {
        if fcntl(raw, F_FULLFSYNC) == 0 { return }
        guard fsync(raw) == 0 else { throw .last }
    }

    func rename(_ source: String, to destination: String, flags: UInt32) throws(VaultError) {
        guard renameatx_np(raw, source, raw, destination, flags) == 0 else { throw .last }
    }

    func unlink(_ name: String) throws(VaultError) {
        guard unlinkat(raw, name, 0) == 0 else { throw .last }
    }
}
