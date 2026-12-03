import Foundation
@testable import GitEngine

/// A scratch repository built with fixed names, emails and dates, so its history is the same on every run.
/// Setup uses its own git environment: no user or system config (which might sign commits) and no inherited `GIT_*`.
///
/// A class, so its folder goes when the test lets go of it: test runs had left over a thousand behind. Keep it in
/// a variable while its path is in use; a temporary, as in `Fixture().root`, is freed at once.
final class Fixture: Sendable {
    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    /// `agui-git-<UUID>`, which holds `root` and anything a test puts next to it.
    private let container: URL
    let root: URL

    init(_ name: String = "repo", objectFormat: String = "sha1", initialize: Bool = true) throws {
        container = FileManager.default.temporaryDirectory.appending(path: "agui-git-\(UUID().uuidString)", directoryHint: .isDirectory)
        root = container.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if initialize {
            try git("init", "-q", "-b", "main", "--object-format=\(objectFormat)")
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: container)
    }

    /// The path git reports: the temporary directory sits behind the `/var` → `/private/var` symlink.
    var realPath: String {
        guard let resolved = realpath(root.path, nil) else { return root.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    @discardableResult
    func git(_ arguments: String..., date: Int = 1_700_000_000) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Git.defaultPath)
        process.arguments = ["-C", root.path] + arguments
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment.merge([
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Ada",
            "GIT_AUTHOR_EMAIL": "ada@example.com",
            "GIT_AUTHOR_DATE": "\(date) +0000",
            "GIT_COMMITTER_NAME": "Ada",
            "GIT_COMMITTER_EMAIL": "ada@example.com",
            "GIT_COMMITTER_DATE": "\(date) +0000",
        ]) { $1 }
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw Failure(description: "git \(arguments.joined(separator: " ")): \(String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Writes `file` (default `<message>.txt`) and commits it.
    func commit(_ message: String, file: String? = nil, date: Int) throws {
        try write(Data("\(message)\n".utf8), to: file ?? "\(message).txt")
        try git("add", "-A")
        try git("commit", "-q", "-m", message, date: date)
    }

    func write(_ contents: Data, to file: String) throws {
        let url = root.appending(path: file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url)
    }
}
