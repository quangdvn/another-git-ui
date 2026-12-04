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

    @Test func aFileTooBigForTheRequestIsCutShort() async throws {
        let model = FakeModel(contextSize: Summarizer.reserve + 300)
        _ = try await Summarizer(model: model).explain(Self.change([Self.file("Big.swift", tokens: 1_000)]))
        let prompt = try #require(model.requests.first?.prompt)
        #expect(prompt.contains("File: Big.swift"))
        #expect(prompt.contains("[cut short]\n"))
        #expect(Summarizer.tokens(prompt) <= 300)
        #expect(model.requests.count == 1)
    }

    // MARK: A sentence for each file, then the summary (M9 step 6)

    @Test func eachFileGetsItsOwnRequestAndASentenceThenTheSummaryIsWrittenFromThem() async throws {
        let model = SentenceModel()
        let progress = ProgressLog()
        let arrived = Arrivals()
        let files = [Self.file("Sources/Palette.swift"), Self.file("Tests/PaletteTests.swift"), Self.file("docs/palette.md"), Self.file("Sources/Index.swift")]

        let summary = try await Summarizer(model: model).explain(Self.change(files), progress: progress.record, sentence: arrived.record)

        #expect(summary == "Adds a palette.\n- Finds things.")
        let requests = model.requests
        #expect(requests.count == 5)
        for file in files {
            let own = requests.filter { $0.prompt.hasPrefix("File: \(file.path)\n") }
            #expect(own.count == 1)
            #expect(own.first?.instructions == Summarizer.fileInstructions)
            #expect(own.first?.maximumTokens == Summarizer.sentenceTokens)
            // No other file is in the request, so a sentence can't be credited to the wrong one.
            #expect(requests.filter { $0.prompt.contains("File: \(file.path)\n") }.count == 1)
        }
        let last = try #require(requests.last)
        #expect(last.instructions == Summarizer.summaryInstructions(.pullRequest))
        #expect(last.maximumTokens == Summarizer.summaryTokens)
        #expect(last.prompt.hasPrefix("Title: Add a command palette\n\nDescription:\nFinds pull requests as you type."))
        // Code, then tests, then documentation, whatever their order in the change.
        let (code, tests, documentation) = try (
            #require(last.prompt.range(of: "Code:\n")), #require(last.prompt.range(of: "Tests:\n")), #require(last.prompt.range(of: "Documentation:\n"))
        )
        #expect(code.lowerBound < tests.lowerBound && tests.lowerBound < documentation.lowerBound)
        #expect(last.prompt.contains("- Sources/Palette.swift: Does Sources/Palette.swift."))
        #expect(last.prompt.contains("- docs/palette.md: Does docs/palette.md."))
        #expect(arrived.paths.sorted() == files.map(\.path).sorted())
        #expect(progress.values == ["0/5", "1/5", "2/5", "3/5", "4/5", "5/5"])
    }

    @Test func atMostTwoFilesAreReadAtOnce() async throws {
        let model = SentenceModel(delay: .milliseconds(30))
        let files = (1...7).map { Self.file("F\($0).swift") }
        _ = try await Summarizer(model: model).explain(Self.change(files))
        #expect(model.mostAtOnce == Summarizer.concurrency)
        #expect(model.requests.count == 8)
    }

    @Test func aNoteReplacesTheModelForFilesItNeedntRead() async throws {
        let model = SentenceModel()
        let arrived = Arrivals()
        let files = [
            Self.file("Code.swift"),
            Change.File(path: "Logo.png", hunks: nil),
            Change.File(path: "Empty.txt", hunks: []),
            Change.File(path: "package-lock.json", hunks: Self.file("x").hunks, note: "Dependency lockfile."),
        ]

        _ = try await Summarizer(model: model).explain(Self.change(files), sentence: arrived.record)

        #expect(model.requests.count == 2)
        #expect(arrived.sentences["Logo.png"] == "Binary file, or too large to show.")
        #expect(arrived.sentences["Empty.txt"] == "No lines changed.")
        #expect(arrived.sentences["package-lock.json"] == "Dependency lockfile.")
        #expect(model.requests.last?.prompt.contains("- package-lock.json: Dependency lockfile.") == true)
    }

    @Test func aRefusedFileGetsANoteAndTheOthersGoOn() async throws {
        let model = SentenceModel(refusing: "Revoke.swift")
        let arrived = Arrivals()
        let files = [Self.file("Revoke.swift"), Self.file("Other.swift")]

        let summary = try await Summarizer(model: model).explain(Self.change(files), sentence: arrived.record)

        #expect(arrived.sentences["Revoke.swift"] == "Apple Intelligence declined to read this file.")
        #expect(arrived.sentences["Other.swift"] == "Does Other.swift.")
        #expect(summary == "Adds a palette.\n- Finds things.")
        // The summary is written from real sentences: the refused file is only named, so the model can't weave
        // "declined" into a theme.
        let last = try #require(model.requests.last?.prompt)
        #expect(!last.contains("declined"))
        #expect(last.contains("- Other.swift: Does Other.swift."))
        #expect(last.hasSuffix("Also changed, not read: Revoke.swift"))
    }

    @Test func aSecondRunReadsOnlyWhatChanged() async throws {
        let model = SentenceModel()
        let cache = SummaryCache()
        let files = [Self.file("A.swift"), Self.file("B.swift"), Self.file("C.swift")]
        _ = try await Summarizer(model: model, cache: cache).explain(Self.change(files))
        #expect(model.requests.count == 4)

        // The same change again costs nothing, and the summary is the one kept.
        let again = try await Summarizer(model: model, cache: cache).explain(Self.change(files))
        #expect(model.requests.count == 4)
        #expect(again == "Adds a palette.\n- Finds things.")

        // A push that changes B asks for B's sentence and the summary, not A's and C's.
        var pushed = files
        pushed[1] = Change.File(path: "B.swift", hunks: UnifiedDiff.parse("@@ -0,0 +1,1 @@\n+let changed = true\n"))
        _ = try await Summarizer(model: model, cache: cache).explain(Self.change(pushed))
        let newRequests = Array(model.requests.dropFirst(4))
        #expect(newRequests.count == 2)
        #expect(newRequests.first?.prompt.hasPrefix("File: B.swift\n") == true)
        #expect(newRequests.last?.instructions == Summarizer.summaryInstructions(.pullRequest))
    }

    @Test func anotherModelVariantDoesntReuseAnAnswer() async throws {
        let cache = SummaryCache()
        let files = [Self.file("A.swift"), Self.file("B.swift")]
        let core = SentenceModel(variant: "core")
        _ = try await Summarizer(model: core, cache: cache).explain(Self.change(files))
        let advanced = SentenceModel(variant: "advanced")
        _ = try await Summarizer(model: advanced, cache: cache).explain(Self.change(files))
        #expect(advanced.requests.count == 3)
    }

    @Test func pastTheLimitTheRestAreOnlyNamed() async throws {
        let model = SentenceModel()
        let files = (1...(Summarizer.maxFiles + 5)).map { Self.file("F\($0).swift") }

        _ = try await Summarizer(model: model).explain(Self.change(files))

        #expect(model.requests.count == Summarizer.maxFiles + 1)
        let last = try #require(model.requests.last?.prompt)
        #expect(last.contains("Also changed, not read: F\(Summarizer.maxFiles + 1).swift, F\(Summarizer.maxFiles + 2).swift"))
        #expect(last.hasSuffix("F\(Summarizer.maxFiles + 5).swift"))
    }

    @Test func cancellingStopsTheReading() async throws {
        let model = SentenceModel(delay: .milliseconds(200))
        let files = (1...6).map { Self.file("F\($0).swift") }
        let task = Task { try await Summarizer(model: model).explain(Self.change(files)) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(model.requests.count < 7)
    }

    @Test func aLoneFileWithANoteIsntSentWhole() async throws {
        let model = FakeModel(contextSize: 8_192)
        let lockfile = Change.File(path: "package-lock.json", hunks: Self.file("x", tokens: 200).hunks, note: "Dependency lockfile.")

        _ = try await Summarizer(model: model).explain(Self.change([lockfile]))

        let prompt = try #require(model.requests.first?.prompt)
        #expect(model.requests.count == 1)
        #expect(prompt.contains("File: package-lock.json: Dependency lockfile.\n"))
        #expect(!prompt.contains("xxxxxxxxxx"))
    }

    @Test func anEmptyAnswerGetsAPlaceholderAndIsAskedAgainNextTime() async throws {
        let model = SentenceModel(fileAnswer: "-\n")
        let cache = SummaryCache()
        let arrived = Arrivals()
        let files = [Self.file("A.swift"), Self.file("B.swift")]

        _ = try await Summarizer(model: model, cache: cache).explain(Self.change(files), sentence: arrived.record)
        #expect(arrived.sentences["A.swift"] == "No sentence was written.")

        let before = model.requests.count
        _ = try await Summarizer(model: model, cache: cache).explain(Self.change(files))
        // Both files are read again: an empty answer isn't kept.
        #expect(model.requests.count - before >= 2)
    }

    @Test func theCacheStopsGrowingAtItsLimit() {
        let cache = SummaryCache()
        for index in 0...SummaryCache.limit + 5 {
            cache.keep("answer", for: "key \(index)")
        }
        #expect(cache.count <= SummaryCache.limit)
        #expect(cache.answer(for: "key \(SummaryCache.limit + 5)") == "answer")
    }

    // MARK: What a file shows the model

    static func lines(_ count: Int, _ make: (Int) -> String) -> [String] {
        (0..<count).map(make)
    }

    static func hunk(_ lines: [String], old: Int = 1, section: String = "", start: Int = 1) -> String {
        "@@ -\(old),\(old == 0 ? 0 : lines.count) +\(start),\(lines.count) @@\(section.isEmpty ? "" : " " + section)\n" + lines.joined(separator: "\n") + "\n"
    }

    @Test func aHunkTooBigIsCutNotDropped() {
        let file = Change.File(path: "A.swift", hunks: UnifiedDiff.parse(Self.hunk(Self.lines(400) { "+let value\($0) = \($0)" })))
        let prompt = Summarizer.prompt(for: file, tokens: 300)
        #expect(prompt.hasPrefix("File: A.swift\n@@ -1,400 +1,400 @@\n+let value0 = 0\n"))
        #expect(prompt.hasSuffix("[cut short]\n"))
        #expect(Summarizer.tokens(prompt) <= 300)
    }

    @Test func aNewFileTooBigIsShownAsItsOutline() throws {
        var lines = ["+/// Finds pull requests.", "+struct Palette {"]
        for index in 0..<200 {
            lines += ["+    func step\(index)() {", "+        deepStatement\(index)()", "+    }"]
        }
        lines.append("+}")
        let file = Change.File(path: "Palette.swift", hunks: UnifiedDiff.parse(Self.hunk(lines, old: 0)))
        let prompt = Summarizer.prompt(for: file, tokens: 400)
        #expect(prompt.contains("(a new file of \(lines.count) lines, shown as its comments and lines indented at most one level)"))
        #expect(prompt.contains("+/// Finds pull requests."))
        #expect(prompt.contains("+struct Palette {"))
        #expect(prompt.contains("+    func step0() {"))
        #expect(!prompt.contains("deepStatement0"))
    }

    @Test func hunksThatDontFitAreListedByTheirSection() {
        let first = Self.hunk(Self.lines(30) { " keep\($0)" }, section: "func first()", start: 1)
        let second = Self.hunk(Self.lines(300) { "+let x\($0) = 1" }, section: "func second()", start: 100)
        let third = Self.hunk(Self.lines(5) { "+tail\($0)" }, section: "func third()", start: 500)
        let file = Change.File(path: "A.swift", hunks: UnifiedDiff.parse(first + second + third))
        let prompt = Summarizer.prompt(for: file, tokens: 400)
        #expect(prompt.contains(" keep29\n"))
        #expect(prompt.contains("[cut short]\n"))
        #expect(!prompt.contains("tail0"))
        #expect(prompt.hasSuffix("Also changed, not shown: func third()\n"))
    }

    @Test func aSmallFileGoesInWhole() {
        let file = Change.File(path: "A.swift", hunks: UnifiedDiff.parse("@@ -1,2 +1,2 @@\n-let old = 1\n+let new = 2\n keep()\n"))
        #expect(Summarizer.prompt(for: file, tokens: 2_000) == "File: A.swift\n@@ -1,2 +1,2 @@\n-let old = 1\n+let new = 2\n keep()\n")
    }

    @Test(arguments: [
        ("Sources/App/Palette.swift", Summarizer.Group.code),
        ("Tests/AppTests/PaletteTests.swift", .tests),
        ("src/palette.test.ts", .tests),
        ("pkg/palette_test.go", .tests),
        ("spec/palette_spec.rb", .tests),
        ("latest.swift", .code),
        ("README.md", .documentation),
        ("docs/guide/setup.html", .documentation),
        (".agents/plans/roll-out-2/04-m9.md", .documentation),
        ("README.md (staged)", .documentation),
        ("notes.md (new, untracked)", .documentation),
        ("Sources/Palette.swift (not staged)", .code),
        ("Tests/PaletteTests.swift (staged)", .tests),
        ("requirements.txt", .code),
        ("CMakeLists.txt", .code),
    ])
    func filesAreGroupedAsCodeTestsOrDocumentation(path: String, group: Summarizer.Group) {
        #expect(Summarizer.Group(path: path) == group)
    }

    // MARK: Names the model made up

    @Test func aQuotedNameTheInputLacksLosesItsCodeStyle() {
        let input = "File: A.swift\n+func send(_ file: File) {}\n+struct Queue {}\n"
        let answer = "`Uploader.send(_:)` retries, `send(_:)` and `Queue` stay, and `Teleport.now()` goes. Unclosed `Queue"
        #expect(Summarizer.madeUpCode(in: answer, input: input) == ["Teleport.now()"])
        #expect(Summarizer.withoutMadeUpCode(answer, input: input) == "`Uploader.send(_:)` retries, `send(_:)` and `Queue` stay, and Teleport.now() goes. Unclosed `Queue")
    }

    @Test func aSentenceIsOneLineWithoutABullet() {
        #expect(Summarizer.oneSentence("- Adds `Queue`.\n  It retries.  \n", input: "Queue") == "Adds `Queue`. It retries.")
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


/// Answers a file's request with "Does <path>." and the summary's with a fixed one, and records what it was asked.
final class SentenceModel: TextModel {
    let contextSize = 8_192
    let name = "Fake"
    let variant: String
    private let delay: Duration
    private let refusing: String?
    private let fileAnswer: String?
    private let state = Mutex<(requests: [(prompt: String, instructions: String, maximumTokens: Int)], now: Int, most: Int)>(([], 0, 0))

    init(delay: Duration = .zero, refusing: String? = nil, fileAnswer: String? = nil, variant: String = "fake") {
        self.delay = delay
        self.refusing = refusing
        self.fileAnswer = fileAnswer
        self.variant = variant
    }

    var requests: [(prompt: String, instructions: String, maximumTokens: Int)] { state.withLock { $0.requests } }
    var mostAtOnce: Int { state.withLock { $0.most } }

    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        state.withLock {
            $0.requests.append((prompt, instructions, maximumTokens))
            $0.now += 1
            $0.most = max($0.most, $0.now)
        }
        defer { state.withLock { $0.now -= 1 } }
        if delay != .zero {
            try await Task.sleep(for: delay)
        }
        guard instructions == Summarizer.fileInstructions else { return "Adds a palette.\n- Finds things." }
        let path = String(prompt.dropFirst("File: ".count).prefix { $0 != "\n" })
        if let refusing, path == refusing {
            throw ModelRefusal()
        }
        return fileAnswer ?? "Does \(path)\(prompt.contains("+let changed") ? ", changed" : "")."
    }
}

final class Arrivals: Sendable {
    private let state = Mutex<[(String, String)]>([])
    var paths: [String] { state.withLock { $0.map(\.0) } }
    var sentences: [String: String] { state.withLock { Dictionary($0) { first, _ in first } } }
    func record(_ path: String, _ sentence: String) { state.withLock { $0.append((path, sentence)) } }
}
