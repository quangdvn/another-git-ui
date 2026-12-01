import Foundation
import Shell

public struct GhLocation: Sendable, Hashable {
    public enum Source: Sendable, Hashable {
        case settings
        case loginShell
        case knownPath
    }

    public var path: String
    public var source: Source

    public init(path: String, source: Source) {
        self.path = path
        self.source = source
    }
}

/// Finds the gh executable. Apps started from Finder get launchd's minimal PATH, so `gh` can't be found by name.
public struct GhLocator: Sendable {
    public static let knownPaths = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"]

    private let runner: any CommandRunner
    private let loginShell: String
    private let isExecutable: @Sendable (String) -> Bool

    public init(
        runner: any CommandRunner,
        loginShell: String = GhLocator.userLoginShell(),
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) {
        self.runner = runner
        self.loginShell = loginShell
        self.isExecutable = isExecutable
    }

    /// Tries the path from Settings, then the user's login shell, then the usual install locations.
    public func locate(override: String? = nil) async -> GhLocation? {
        if let override = override.map({ NSString(string: $0).expandingTildeInPath }), !override.isEmpty, isExecutable(override) {
            return GhLocation(path: override, source: .settings)
        }
        if let path = await pathFromLoginShell() {
            return GhLocation(path: path, source: .loginShell)
        }
        if let path = Self.knownPaths.first(where: isExecutable) {
            return GhLocation(path: path, source: .knownPath)
        }
        return nil
    }

    private func pathFromLoginShell() async -> String? {
        let command = Command(loginShell, ["-lc", "command -v gh"], timeout: .seconds(3))
        guard let output = try? await runner.run(command), output.isSuccess else {
            return nil
        }
        // Shell profiles may print banners, so take the last line that is an executable path.
        return output.stdoutText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("/") && isExecutable($0) }
    }

    /// `$SHELL`, else the shell in the user's account record, else zsh.
    public static func userLoginShell(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let shell = environment["SHELL"], !shell.isEmpty {
            return shell
        }
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            return String(cString: shell)
        }
        return "/bin/zsh"
    }
}
