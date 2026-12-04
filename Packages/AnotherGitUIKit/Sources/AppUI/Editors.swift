import AppKit
import AppState
import SwiftUI

/// An installed editor that opens folders, and files at a line in its documented form (M8).
struct Editor: Equatable, Identifiable, Sendable {
    /// The editors the app knows, in the order it picks one when Settings ▸ Editors hasn't.
    enum Kind: String, CaseIterable, Sendable {
        case vsCode = "com.microsoft.VSCode"
        case cursor = "com.todesktop.230313mzl4w4u92"
        case zed = "dev.zed.Zed"
        case sublimeText = "com.sublimetext.4"
        case intelliJ = "com.jetbrains.intellij"
        case intelliJCommunity = "com.jetbrains.intellij.ce"
        case xcode = "com.apple.dt.Xcode"
    }

    /// How an editor opens a file at a line.
    enum Launch: Equatable {
        /// A link the editor handles.
        case link(URL)
        /// Its command-line tool, the arguments, and what to add to the tool's environment.
        case command(String, [String], environment: [String: String] = [:])
    }

    let kind: Kind
    let application: URL

    var id: String { kind.rawValue }

    /// The name it's installed under, such as "Visual Studio Code".
    var name: String { application.deletingPathExtension().lastPathComponent }

    static var installed: [Editor] {
        Kind.allCases.compactMap { kind in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: kind.rawValue).map { Editor(kind: kind, application: $0) }
        }
    }

    /// The editor chosen in Settings ▸ Editors when it's installed, else the first installed; nil when there's none.
    static func chosen(_ id: String? = UserDefaults.standard.string(forKey: SettingsKey.editor), among installed: [Editor] = Editor.installed) -> Editor? {
        installed.first { $0.id == id } ?? installed.first
    }

    /// What opens folders: the chosen editor, or Finder when there's none.
    static var chosenName: String { chosen()?.name ?? "Finder" }

    static func open(_ folder: URL) {
        if let editor = chosen() {
            NSWorkspace.shared.open([folder], withApplicationAt: editor.application, configuration: NSWorkspace.OpenConfiguration())
        } else {
            reveal(folder)
        }
    }

    static func reveal(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// How this editor opens `file` at `line`, from its documentation.
    func launch(file: String, line: Int) -> Launch {
        switch kind {
        case .vsCode, .cursor:
            // Their own command-line tool: VS Code asks before it opens a file from a `vscode://file` link, by default
            // (security.promptForLocalFileProtocolHandling), in an alert that holds up every later open until answered.
            return .command(application.appending(path: "Contents/Resources/app/bin/\(kind == .cursor ? "cursor" : "code")").path, ["--goto", "\(file):\(line)"])
        case .zed:
            return .link(URL(string: "zed://file\(Self.encoded(file)):\(line)")!)
        case .intelliJ, .intelliJCommunity:
            return .link(URL(string: "idea://open?file=\(Self.encoded(file))&line=\(line)")!)
        case .sublimeText:
            return .command(application.appending(path: "Contents/SharedSupport/bin/subl").path, ["\(file):\(line)"])
        case .xcode:
            // xed opens the Xcode `DEVELOPER_DIR` names; by default, the one xcode-select points at, which can be the
            // Command Line Tools, where xed fails.
            return .command("/usr/bin/xed", ["--line", String(line), file], environment: ["DEVELOPER_DIR": application.appending(path: "Contents/Developer").path])
        }
    }

    func open(file: String, line: Int) {
        switch launch(file: file, line: line) {
        case .link(let url):
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
        case .command(let tool, let arguments, let environment):
            // Without its tool, or when the tool fails, the editor still opens the file, at the top.
            let fallback: @Sendable () -> Void = { [application] in
                Task { @MainActor in
                    NSWorkspace.shared.open([URL(fileURLWithPath: file)], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            process.terminationHandler = { process in
                if process.terminationStatus != 0 {
                    fallback()
                }
            }
            do {
                try process.run()
            } catch {
                fallback()
            }
        }
    }

    /// Letters, digits, `/` and `-._~` stay; the rest, such as spaces, `#`, `&`, `+` and non-ASCII characters, is
    /// percent-encoded, so the path reads back the same from a link's path or query.
    static func encoded(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: pathCharacters) ?? path
    }

    private static let pathCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/-._~")
}

/// Opens a checkout's files in the chosen editor, at a line (M8). A local repository's views set it; diffs and blames
/// with no checkout behind them, such as a pull request's, have none, so they offer no editor item.
struct EditorOpener: Equatable, Sendable {
    let root: String
    let editor: Editor

    var name: String { editor.name }

    func title(line: Int) -> String {
        "Open in \(editor.name) at Line \(line)"
    }

    /// Whether the checkout has `path`: a file renamed or deleted after the revision shown isn't there.
    func canOpen(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root + "/" + path)
    }

    /// Opens `path`, relative to the checkout, at `line`.
    func open(_ path: String, line: Int) {
        editor.open(file: root + "/" + path, line: line)
    }
}

extension EnvironmentValues {
    @Entry var editorOpener: EditorOpener?
}
