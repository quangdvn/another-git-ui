import Diff
import Foundation
import Synchronization
import Testing
@testable import Summaries

/// Answers every request with a numbered bullet and records what it was asked.
final class FakeModel: TextModel {
    let contextSize: Int
    let name = "Fake"
    private let log = Mutex<[(prompt: String, instructions: String, maximumTokens: Int)]>([])

    init(contextSize: Int) {
        self.contextSize = contextSize
    }

    var requests: [(prompt: String, instructions: String, maximumTokens: Int)] {
        log.withLock { $0 }
    }

    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        let count = log.withLock { log in
            log.append((prompt, instructions, maximumTokens))
            return log.count
        }
        return "- summary \(count)\n"
    }
}

final class ProgressLog: Sendable {
    private let log = Mutex<[SummaryProgress]>([])
    var values: [String] { log.withLock { $0.map { "\($0.done)/\($0.total)" } } }
    func record(_ progress: SummaryProgress) { log.withLock { $0.append(progress) } }
}

@Suite struct SummarizerTests {
    /// A file whose diff is about `tokens` tokens long.
    static func file(_ path: String, tokens: Int = 20) -> Change.File {
        let line = String(repeating: "x", count: 59)
        let lines = (0..<max(tokens / 20, 1)).map { _ in "+\(line)" }.joined(separator: "\n")
        return Change.File(path: path, hunks: UnifiedDiff.parse("@@ -0,0 +1,\(lines.split(separator: "\n").count) @@\n\(lines)\n"))
    }

    static func change(_ files: [Change.File]) -> Change {
        Change(kind: .pullRequest, title: "Add a command palette", description: "Finds pull requests as you type.", files: files)
    }

    @Test func aChangeThatFitsIsExplainedInOneRequest() async throws {
        let model = FakeModel(contextSize: 8_192)
        let progress = ProgressLog()
        let files = [Change.File(path: "A.swift", hunks: UnifiedDiff.parse("@@ -1,2 +1,2 @@\n-let old = 1\n+let new = 2\n keep()\n"))]

        let summary = try await Summarizer(model: model).explain(Self.change(files), progress: progress.record)

        #expect(summary == "- summary 1")
        #expect(model.requests.count == 1)
        let prompt = try #require(model.requests.first?.prompt)
        #expect(prompt.contains("Title: Add a command palette"))
        #expect(prompt.contains("Finds pull requests as you type."))
        #expect(prompt.contains("File: A.swift\n@@ -1,2 +1,2 @@\n-let old = 1\n+let new = 2\n keep()\n"))
        #expect(model.requests.first?.instructions.contains("one sentence on what the pull request does and why") == true)
        #expect(progress.values == ["0/1", "1/1"])
    }

    @Test func aLongerChangeIsSummarizedInPartsThenCombined() async throws {
        // A 500-token budget holds two of these 200-token files at a time.
        let model = FakeModel(contextSize: Summarizer.reserve + 500)
        let progress = ProgressLog()
        let files = (1...6).map { Self.file("F\($0).swift", tokens: 200) }

        let summary = try await Summarizer(model: model).explain(Self.change(files), progress: progress.record)

        #expect(summary == "- summary 4")
        let requests = model.requests
        #expect(requests.count == 4)
        #expect(requests[0].prompt.contains("File: F1.swift") && requests[0].prompt.contains("File: F2.swift"))
        #expect(!requests[0].prompt.contains("File: F3.swift"))
        #expect(requests[2].prompt.contains("File: F6.swift"))
        #expect(requests.prefix(3).allSatisfy { Summarizer.tokens($0.prompt) <= 500 })
        #expect(requests[3].prompt.contains("Summaries of the changes, part by part:\n- summary 1\n- summary 2\n- summary 3"))
        #expect(requests[3].prompt.contains("Title: Add a command palette"))
        #expect(requests[3].instructions.contains("part by part"))
        #expect(requests.map(\.maximumTokens) == [200, 200, 200, 450])
        #expect(progress.values == ["0/4", "1/4", "2/4", "3/4", "4/4"])
    }

    @Test func aFileTooBigForAPartIsCutShort() async throws {
        let model = FakeModel(contextSize: Summarizer.reserve + 300)
        _ = try await Summarizer(model: model).explain(Self.change([Self.file("Big.swift", tokens: 1_000)]))
        let part = try #require(model.requests.first?.prompt)
        #expect(part.hasPrefix("File: Big.swift"))
        #expect(part.hasSuffix("[cut short]\n"))
        #expect(Summarizer.tokens(part) <= 300)
    }

    @Test func partsStopAtTheLimitAndTheRestAreNamed() async throws {
        let model = FakeModel(contextSize: Summarizer.reserve + 300)
        let files = (1...20).map { Self.file("F\($0).swift", tokens: 280) }

        _ = try await Summarizer(model: model).explain(Self.change(files))

        let requests = model.requests
        #expect(requests.count == Summarizer.maxParts + 1)
        let combined = try #require(requests.last?.prompt)
        #expect(combined.contains("Also changed, not read: F9.swift, F10.swift"))
        #expect(combined.contains("F20.swift"))
    }

    @Test func answersGetOneBulletMarkerPerLine() {
        #expect(Summarizer.tidy("Adds a palette.  \n\n- - Added `.commands`  \n* Moved navigation\n  •  - Check: focus\n- **Check**: paths\nCheck: caching\n") == "Adds a palette.\n\n- Added `.commands`\n- Moved navigation\n- Check: focus\n- Check: paths\n- Check: caching")
    }

    @Test func binaryFilesAreNamedWithoutADiff() {
        #expect(Summarizer.text(Change.File(path: "Logo.png", hunks: nil)) == "File: Logo.png (binary or too large to show)\n")
    }
}

/// Opt-in: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter SummarizerLiveTests`.
/// Explains a real commit of this repository with Apple Intelligence on this Mac.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct SummarizerLiveTests {
    @Test func appleIntelligenceExplainsARealCommit() async throws {
        let commit = ProcessInfo.processInfo.environment["AGUI_SUMMARY_COMMIT"] ?? "HEAD"
        let message = try Self.git("log", "-1", "--format=%B", commit)
        let patch = try Self.git("show", "--format=", "--no-color", "--no-ext-diff", commit)
        let files = patch.components(separatedBy: "\ndiff --git ").compactMap { section -> Change.File? in
            guard let path = section.split(separator: "\n").first(where: { $0.hasPrefix("+++ b/") })?.dropFirst(6) else { return nil }
            return Change.File(path: String(path), hunks: UnifiedDiff.parse(section))
        }
        let model = try FoundationTextModel()
        let progress = ProgressLog()
        let started = ContinuousClock.now

        let summary = try await Summarizer(model: model).explain(
            Change(kind: .commit, title: String(message.prefix { $0 != "\n" }), description: message, files: files), progress: progress.record
        )

        print("SUMMARY \(model.name) context=\(model.contextSize) files=\(files.count) progress=\(progress.values) in \(ContinuousClock.now - started):\n\(summary)")
        #expect(summary.contains("- "))
    }

    static func git(_ arguments: String...) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", URL(fileURLWithPath: #filePath).deletingLastPathComponent().path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
