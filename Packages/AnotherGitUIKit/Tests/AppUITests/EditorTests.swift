import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AppState
@testable import AppUI

/// M8: each editor opens a file at a line in its documented form, Settings ▸ Editors picks one, and its snippets send
/// links the app reads.
@MainActor
@Suite struct EditorTests {
    static let file = "/Users/octo/My Project/café #1&2+.swift"

    static func editor(_ kind: Editor.Kind, _ name: String) -> Editor {
        Editor(kind: kind, application: URL(fileURLWithPath: "/Applications/\(name).app"))
    }

    @Test func eachEditorOpensAFileAtALineItsOwnWay() throws {
        let path = "/Users/octo/My%20Project/caf%C3%A9%20%231%262%2B.swift"
        #expect(Self.editor(.vsCode, "Visual Studio Code").launch(file: Self.file, line: 12)
            == .command("/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code", ["--goto", "\(Self.file):12"]))
        #expect(Self.editor(.cursor, "Cursor").launch(file: Self.file, line: 12)
            == .command("/Applications/Cursor.app/Contents/Resources/app/bin/cursor", ["--goto", "\(Self.file):12"]))
        #expect(Self.editor(.zed, "Zed").launch(file: Self.file, line: 12) == .link(try #require(URL(string: "zed://file\(path):12"))))
        #expect(Self.editor(.intelliJ, "IntelliJ IDEA").launch(file: Self.file, line: 12) == .link(try #require(URL(string: "idea://open?file=\(path)&line=12"))))
        #expect(Self.editor(.sublimeText, "Sublime Text").launch(file: Self.file, line: 12)
            == .command("/Applications/Sublime Text.app/Contents/SharedSupport/bin/subl", ["\(Self.file):12"]))
        // xed runs the chosen Xcode's, not whatever xcode-select points at, which can be the Command Line Tools.
        #expect(Self.editor(.xcode, "Xcode-beta").launch(file: Self.file, line: 12)
            == .command("/usr/bin/xed", ["--line", "12", Self.file], environment: ["DEVELOPER_DIR": "/Applications/Xcode-beta.app/Contents/Developer"]))
    }

    @Test func theChosenEditorIsUsedWhileItIsInstalled() {
        let code = Self.editor(.vsCode, "Visual Studio Code")
        let zed = Self.editor(.zed, "Zed")
        #expect(Editor.chosen("dev.zed.Zed", among: [code, zed]) == zed)
        #expect(Editor.chosen("com.sublimetext.4", among: [code, zed]) == code)
        #expect(Editor.chosen(nil, among: [code, zed]) == code)
        #expect(Editor.chosen("dev.zed.Zed", among: []) == nil)
    }

    /// What VS Code and a JetBrains IDE run, filled in as they would, then sent through `open`, which percent-encodes
    /// spaces: the app reads back the file and the line.
    @Test func theSnippetsSendLinksTheAppReads() throws {
        let file = "/Users/octo/My Project/a&b #2.swift"
        let json = try #require(try JSONSerialization.jsonObject(with: Data(EditorsSection.vsCodeTasks.utf8)) as? [String: Any])
        let tasks = try #require(json["tasks"] as? [[String: Any]])
        let vsCode = try tasks.map { task in
            #expect(task["type"] as? String == "process")
            #expect(task["command"] as? String == "open")
            let arguments = try #require(task["args"] as? [String])
            return arguments[0].replacingOccurrences(of: "${lineNumber}", with: "7").replacingOccurrences(of: "${file}", with: file)
        }
        let jetBrains = EditorsSection.jetBrainsArguments.split(separator: "\n").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).replacingOccurrences(of: "$LineNumber$", with: "7").replacingOccurrences(of: "$FilePath$", with: file)
        }
        for links in [vsCode, jetBrains] {
            let read = try links.map { try #require(URL(string: $0.replacingOccurrences(of: " ", with: "%20"))) }.map(DeepLink.init(url:))
            #expect(read == [.blame(path: file, line: 7), .history(path: file, line: 7)])
        }
    }

    @Test func settingsShowsTheEditorsInLightAndDark() throws {
        let installed = [Self.editor(.vsCode, "Visual Studio Code"), Self.editor(.cursor, "Cursor"), Self.editor(.zed, "Zed"),
                         Self.editor(.intelliJ, "IntelliJ IDEA"), Self.editor(.xcode, "Xcode")]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = Form { EditorsSection(installed: installed) }
                .formStyle(.grouped)
                .frame(width: 520)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 520, appearance: appearance, name: "settings-editors-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
