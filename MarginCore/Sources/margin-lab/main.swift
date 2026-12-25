import Foundation
import MarginCore
import MarginFixtures

// Development helper: builds synthetic vaults and runs a save that is killed at a chosen point.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "vault":
    guard arguments.count == 3, let count = Int(arguments[2]) else { fail("usage: margin-lab vault <folder> <notes>") }
    try FixtureVault.create(at: URL(fileURLWithPath: arguments[1], isDirectory: true), notes: count)
case "crash-save":
    guard arguments.count == 5, let stage = TransactionStage(rawValue: arguments[4]) else {
        fail("usage: margin-lab crash-save <vault> <recovery> <note> <stage>")
    }
    let root = try VaultRoot(url: URL(fileURLWithPath: arguments[1], isDirectory: true))
    let store = try RecoveryStore(folder: URL(fileURLWithPath: arguments[2], isDirectory: true))
    guard let path = VaultPath(arguments[3]) else { fail("bad note path") }
    let base = try root.read(path).data
    let candidate = base + Data("local edit\n".utf8)
    try store.save(Draft(
        id: UUID(), vault: root.id, vaultName: "vault", path: path, revision: 1,
        saved: Date(), base: Digest(of: base), contents: candidate
    ))
    let replacement = NoteReplacement(root: root, journal: store) { reached in
        if reached == stage { kill(getpid(), SIGKILL) }
    }
    _ = try replacement.replace(path, base: base, with: candidate)
default:
    fail("usage: margin-lab vault|crash-save …")
}
