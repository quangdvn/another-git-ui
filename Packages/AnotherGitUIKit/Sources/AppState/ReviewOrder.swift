import Foundation
import GitHubAPI

/// The `linguist-generated` and `linguist-vendored` marks of a repository's root `.gitattributes`, as GitHub's linguist
/// reads them (M9). A pattern without a slash matches a name at any depth, one with a slash matches from the root, and
/// `**` matches any number of folders. A value other than `false` sets a mark, as in linguist.
///
/// The file is read at a pull request's head, so its author writes it: matching takes time in step with the pattern
/// and the path, never backtracking, and lines git ignores for their length are ignored here too.
public struct GitAttributes: Sendable, Equatable {
    enum Attribute: String, Sendable, CaseIterable {
        case generated = "linguist-generated"
        case vendored = "linguist-vendored"
    }

    /// What a line says about an attribute: `attr` or `attr=value` sets it (unless the value is `false`), `-attr` unsets
    /// it, and `!attr` makes it unspecified again, leaving linguist's own rules to decide.
    enum State: Sendable, Equatable {
        case set, unset, unspecified
    }

    /// A pattern's part between slashes, read once with the file, so trying it costs the same at every place.
    struct Part: Sendable, Equatable {
        var text: String
        /// `**`, which matches any number of components.
        var isAnyFolders: Bool
        /// No `*`, `?`, `[` or `\\`: it matches only a name of the same bytes.
        var isLiteral: Bool
        /// Its first byte, when that's literal: a name must start with it.
        var literalFirst: UInt8?
        var byteCount: Int

        init(_ text: String) {
            let bytes = text.utf8
            self.text = text
            isAnyFolders = text == "**"
            isLiteral = !bytes.contains(where: GitAttributes.wildcards.contains)
            literalFirst = bytes.first.flatMap { GitAttributes.wildcards.contains($0) ? nil : $0 }
            byteCount = bytes.count
        }
    }

    struct Rule: Sendable, Equatable {
        /// Matched one path component each.
        var parts: [Part]
        var state: State
    }

    /// Each attribute's rules in the file's order, so looking one up never walks the other's.
    var rules: [Attribute: [Rule]]

    var ruleCount: Int {
        rules.values.reduce(0) { $0 + $1.count }
    }

    /// Git ignores a line this long or longer, with a warning (Apple Git 2.54, measured 2026-12-04).
    static let maxLineLength = 2_048

    static let wildcards: Set<UInt8> = [UInt8(ascii: "*"), UInt8(ascii: "?"), UInt8(ascii: "["), UInt8(ascii: "\\")]

    public init(_ text: String) {
        var rules: [Attribute: [Rule]] = [:]
        for line in text.split(whereSeparator: \.isNewline) where line.utf8.count < Self.maxLineLength {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // `!` patterns aren't allowed in .gitattributes, and `[attr]` lines define macros.
            guard let pattern = fields.first, !pattern.hasPrefix("#"), !pattern.hasPrefix("!"), !pattern.hasPrefix("[attr]"),
                  let parts = Self.parts(pattern) else { continue }
            var states: [Attribute: State] = [:]
            for field in fields.dropFirst() {
                for attribute in Attribute.allCases {
                    let name = attribute.rawValue
                    if field == name {
                        states[attribute] = .set
                    } else if field.hasPrefix(name + "=") {
                        states[attribute] = field == name + "=false" ? .unset : .set
                    } else if field == "-" + name {
                        states[attribute] = .unset
                    } else if field == "!" + name {
                        states[attribute] = .unspecified
                    }
                }
            }
            for (attribute, state) in states {
                rules[attribute, default: []].append(Rule(parts: parts, state: state))
            }
        }
        self.rules = rules
    }

    /// The same, off the caller's actor: the text can be GitHub's 512,000 bytes, all the pull request author's.
    @concurrent
    static func read(_ text: String) async -> GitAttributes {
        GitAttributes(text)
    }

    /// Whether the last pattern that marks `path` generated or not says it is; nil when none does.
    public func isGenerated(_ path: String) -> Bool? {
        var budget = Int.max
        return value(of: .generated, for: path, budget: &budget)
    }

    /// Whether the last pattern that marks `path` vendored or not says it is; nil when none does.
    public func isVendored(_ path: String) -> Bool? {
        var budget = Int.max
        return value(of: .vendored, for: path, budget: &budget)
    }

    /// `budget` loses the work done, in the steps `matches(part:name:budget:)` counts; it stops once that's spent.
    func value(of attribute: Attribute, for path: String, budget: inout Int) -> Bool? {
        guard let rules = rules[attribute] else { return nil }
        let components = path.split(separator: "/").map(String.init)
        for rule in rules.reversed() {
            guard budget >= 0 else { return nil }
            guard Self.matches(rule.parts, components, budget: &budget) else { continue }
            switch rule.state {
            case .set: return true
            case .unset: return false
            case .unspecified: return nil
            }
        }
        return nil
    }

    /// Nil for a folder's pattern (`dir/`), which matches no file in .gitattributes. `**/**` is one `**`.
    static func parts(_ pattern: String) -> [Part]? {
        guard !pattern.hasSuffix("/") else { return nil }
        var parts: [Part] = pattern.contains("/") ? [] : [Part("**")]
        for text in pattern.drop(while: { $0 == "/" }).split(separator: "/", omittingEmptySubsequences: false) {
            if text == "**", parts.last?.isAnyFolders == true {
                continue
            }
            parts.append(Part(String(text)))
        }
        return parts
    }

    /// Whether the parts match the path's components, `**` matching any number of them. Part by part, it keeps which
    /// leading components the parts so far can match, so each part is tried once at each place. `budget` loses the
    /// work done; past it, matching stops and says no.
    static func matches(_ pattern: [Part], _ path: [String], budget: inout Int) -> Bool {
        budget -= 16 + pattern.count
        guard pattern.contains(where: \.isAnyFolders) else {
            guard pattern.count == path.count else { return false }
            for (part, name) in zip(pattern, path) where budget < 0 || !matches(part: part, name: name, budget: &budget) {
                return false
            }
            return true
        }
        // Most paths are told apart before the table: by the file's name, or by having fewer components than the
        // pattern's other parts.
        if let last = pattern.last, !last.isAnyFolders {
            guard let name = path.last, matches(part: last, name: name, budget: &budget) else { return false }
        }
        guard pattern.count(where: { !$0.isAnyFolders }) <= path.count else { return false }
        // reached[j]: the parts so far match the first j components.
        var reached = [Bool](repeating: false, count: path.count + 1)
        reached[0] = true
        for part in pattern {
            budget -= path.count + 1
            guard budget >= 0 else { return false }
            if part.isAnyFolders {
                if let first = reached.firstIndex(of: true) {
                    for index in first...path.count {
                        reached[index] = true
                    }
                }
            } else {
                // Backwards, so each place still reads where the parts before reached.
                for index in stride(from: path.count, through: 1, by: -1) {
                    reached[index] = reached[index - 1] && matches(part: part, name: path[index - 1], budget: &budget)
                }
                reached[0] = false
            }
            guard reached.contains(true) else { return false }
        }
        return reached[path.count]
    }

    /// Whether one part matches one name, as `fnmatch` without flags does, byte by byte. Its work is counted against
    /// `budget`: macOS's `fnmatch` took 1.6–2.6 ns for each pair of the part's and the name's bytes, up to 4.5 ns in
    /// brackets of character classes, plus its call (Release build, 2026-12-04). So it's skipped where the part's first
    /// byte or its whole text tells.
    static func matches(part: Part, name: String, budget: inout Int) -> Bool {
        let bytes = name.utf8
        if part.isLiteral {
            guard part.byteCount == bytes.count else {
                budget -= 1
                return false
            }
            budget -= bytes.count + 1
            return part.text.utf8.elementsEqual(bytes)
        }
        if let first = part.literalFirst, bytes.first != first {
            budget -= 1
            return false
        }
        budget -= (part.byteCount + 1) * (bytes.count + 1) + 64
        return fnmatch(part.text, name, 0) == 0
    }
}

/// The order to review a pull request's files in (M9): code first, the most changed first; then tests; then generated
/// files, vendored code and lockfiles. A file says why it's where it is, and how many other open pull requests change it.
public enum ReviewOrder {
    public enum Kind: Sendable, Equatable {
        case code, test, generated, vendored, lockfile

        var rank: Int {
            switch self {
            case .code: 0
            case .test: 1
            case .generated, .vendored, .lockfile: 2
            }
        }
    }

    public struct Entry: Sendable, Equatable {
        public var file: PullRequestFile
        public var kind: Kind
        /// How many of the repository's other open pull requests change the file, among those read.
        public var touchedBy: Int

        /// Nil for code no other open pull request changes: its size, beside it, is what places it.
        public var reason: String? {
            let kind: String? = switch kind {
            case .code: nil
            case .test: "test"
            case .generated: "generated"
            case .vendored: "vendored"
            case .lockfile: "lockfile"
            }
            let touched = touchedBy == 0 ? nil : "touched by \(touchedBy) open \(touchedBy == 1 ? "PR" : "PRs")"
            let parts = [kind, touched].compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// The same, off the main actor: the head's .gitattributes is the pull request author's, so it can be slow to
    /// match. Nil when the task was cancelled.
    @concurrent
    public static func ordered(
        _ files: [PullRequestFile], attributes: GitAttributes?, openPullRequests: OpenPullRequestPaths?, excluding number: Int
    ) async -> [Entry]? {
        let entries = make(files, attributes: attributes, openPullRequests: openPullRequests, excluding: number)
        return Task.isCancelled ? nil : entries
    }

    /// One to two seconds of matching a .gitattributes at worst, in the steps `GitAttributes` counts. It's the pull request
    /// author's file, so past that it's left out, and known names decide.
    static let attributesBudget = 400_000_000

    /// `number` is the pull request's own, left out of the open ones. A cancelled task gets nothing back.
    public static func make(
        _ files: [PullRequestFile], attributes: GitAttributes?, openPullRequests: OpenPullRequestPaths?, excluding number: Int
    ) -> [Entry] {
        var touched: [String: Int] = [:]
        for (other, paths) in openPullRequests?.byNumber ?? [:] where other != number {
            for path in Set(paths) {
                touched[path, default: 0] += 1
            }
        }
        guard let kinds = kinds(of: files.map(\.path), attributes: attributes) else { return [] }
        let entries = zip(files, kinds).map { file, kind in
            let others = max(touched[file.path] ?? 0, file.previousPath.flatMap { touched[$0] } ?? 0)
            return Entry(file: file, kind: kind, touchedBy: others)
        }
        return entries.sorted { a, b in
            if a.kind.rank != b.kind.rank {
                return a.kind.rank < b.kind.rank
            }
            let (churnA, churnB) = (a.file.additions + a.file.deletions, b.file.additions + b.file.deletions)
            return churnA != churnB ? churnA > churnB : a.file.path < b.file.path
        }
    }

    /// Each path's kind; nil when the task was cancelled. Once matching the .gitattributes has done
    /// `attributesBudget` steps, it's left out for every path.
    static func kinds(of paths: [String], attributes: GitAttributes?) -> [Kind]? {
        var budget = attributesBudget
        var kinds: [Kind] = []
        kinds.reserveCapacity(paths.count)
        for path in paths {
            if Task.isCancelled {
                return nil
            }
            kinds.append(kind(of: path, attributes: attributes, budget: &budget))
            if budget < 0, attributes != nil {
                log.notice("review order: .gitattributes left out after \(kinds.count, privacy: .public) of \(paths.count, privacy: .public) files")
                return Self.kinds(of: paths, attributes: nil)
            }
        }
        return kinds
    }

    static func kind(of path: String, attributes: GitAttributes?) -> Kind {
        var budget = Int.max
        return kind(of: path, attributes: attributes, budget: &budget)
    }

    static func kind(of path: String, attributes: GitAttributes?, budget: inout Int) -> Kind {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        if lockfiles.contains(name) {
            return .lockfile
        }
        if attributes?.value(of: .generated, for: path, budget: &budget) ?? generatedSuffixes.contains(where: { name.hasSuffix($0) }) {
            return .generated
        }
        if attributes?.value(of: .vendored, for: path, budget: &budget) ?? isVendored(path) {
            return .vendored
        }
        return isTest(path) ? .test : .code
    }

    /// Folders linguist calls vendored, from its vendor.yml (github-linguist/linguist, read 2026-12-04): dependencies
    /// and built output. Its `(3rd|third)[-_]?party/` matches the end of a folder's name.
    static let vendoredFolders: Set<String> = ["vendor", "vendors", "Vendor", "node_modules", "bower_components", "dist", "Carthage"]

    static let thirdPartyEndings = ["3rdparty", "3rd-party", "3rd_party", "thirdparty", "third-party", "third_party"]

    static func isVendored(_ path: String) -> Bool {
        path.split(separator: "/").dropLast().contains { folder in
            if vendoredFolders.contains(String(folder)) {
                return true
            }
            let name = folder.lowercased()
            return thirdPartyEndings.contains(where: { name.hasSuffix($0) })
        }
    }

    /// Dependency lockfiles, by name.
    static let lockfiles: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock", "bun.lockb", "deno.lock",
        "Cargo.lock", "Gemfile.lock", "gems.locked", "Podfile.lock", "Package.resolved", "Cartfile.resolved", "composer.lock",
        "poetry.lock", "Pipfile.lock", "uv.lock", "pdm.lock", "pixi.lock", "go.sum", "go.work.sum", "mix.lock", "pubspec.lock",
        "flake.lock", "packages.lock.json", "gradle.lockfile", "shard.lock", "conan.lock", "MODULE.bazel.lock",
    ]

    /// Files that tools write, by the end of their name, when .gitattributes doesn't say.
    static let generatedSuffixes = [
        ".min.js", ".min.css", ".js.map", ".css.map", ".pb.go", ".pb.swift", ".pb.cc", ".pb.h", "_pb2.py", "_pb2_grpc.py",
        ".g.dart", ".freezed.dart",
    ]

    static let testFolders: Set<String> = ["test", "tests", "__tests__", "__mocks__", "__snapshots__", "spec", "specs", "testdata", "e2e"]

    static func isTest(_ path: String) -> Bool {
        let components = path.split(separator: "/")
        if components.dropLast().contains(where: { testFolders.contains($0.lowercased()) }) {
            return true
        }
        guard let name = components.last else { return false }
        if name.hasPrefix("test_") || [".test.", ".spec.", "_test.", "_spec."].contains(where: { name.contains($0) }) {
            return true
        }
        let stem = name.split(separator: ".").first ?? name
        return ["Test", "Tests", "Spec", "Specs"].contains(where: { stem.hasSuffix($0) })
    }
}

/// The paths of each repository's most recently updated open pull requests, shared by its pull requests and kept for
/// 10 minutes (M9). Pull requests opened together share one request.
@MainActor
public final class OpenPullRequestsCache {
    public static let lifetime: Duration = .seconds(600)

    private var entries: [String: (read: ContinuousClock.Instant, task: Task<OpenPullRequestPaths, any Error>)] = [:]
    private let now: @MainActor () -> ContinuousClock.Instant

    public init(now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

    /// `key` names the repository and its host.
    func paths(_ key: String, read: @escaping @Sendable () async throws -> OpenPullRequestPaths) async throws -> OpenPullRequestPaths {
        if let entry = entries[key], now() - entry.read < Self.lifetime {
            return try await entry.task.value
        }
        let task = Task { try await read() }
        entries[key] = (now(), task)
        do {
            return try await task.value
        } catch {
            if entries[key]?.task == task {
                entries[key] = nil
            }
            throw error
        }
    }
}
