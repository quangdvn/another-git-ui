import Foundation
import GitEngine

/// An issue or pull request a text names: `#12`, `GH-12`, `owner/name#12`, or its page on GitHub (M7).
public struct IssueReference: Sendable, Hashable, Identifiable {
    public var owner: String
    public var name: String
    public var number: Int

    public init(owner: String, name: String, number: Int) {
        self.owner = owner
        self.name = name
        self.number = number
    }

    public var id: Self { self }

    /// Whether it's one of `repository`'s; GitHub's names don't depend on case.
    public func isIn(_ repository: GitHubRepository?) -> Bool {
        repository.map { owner.lowercased() == $0.owner.lowercased() && name.lowercased() == $0.name.lowercased() } ?? false
    }
}

/// A pattern of the user's, such as a tracker's issue keys (Settings ▸ Autolinks), or one a repository sets on GitHub.
public struct CustomAutolink: Sendable, Hashable, Codable {
    /// Such as `ABC-`.
    public var prefix: String
    /// Such as `https://tracker.example.com/browse/ABC-<num>`: `<num>` takes what follows the prefix.
    public var urlTemplate: String
    /// What follows the prefix may have letters too, not only digits.
    public var isAlphanumeric: Bool

    public init(prefix: String, urlTemplate: String, isAlphanumeric: Bool = false) {
        self.prefix = prefix
        self.urlTemplate = urlTemplate
        self.isAlphanumeric = isAlphanumeric
    }
}

/// What a link in a commit's message leads to.
public enum Autolink: Sendable, Hashable {
    case reference(IssueReference)
    /// A commit of the repository, by its full or abbreviated ID.
    case commit(String)
    case url(URL)
}

public struct AutolinkMatch: Sendable, Equatable {
    public var range: Range<String.Index>
    public var link: Autolink
}

/// Finds the links in commit messages, as GitHub does: URLs, `#12`, `GH-12` and `owner/name#12`, commit IDs, and custom
/// patterns. Nothing in a code span links, and nothing in an email address.
public struct Autolinker: Sendable, Equatable {
    /// The repository `#12`, `GH-12` and its own URLs belong to; without one, only URLs, commits and custom patterns link.
    public let repository: GitHubRepository?
    public let customAutolinks: [CustomAutolink]
    private let custom: [(autolink: CustomAutolink, pattern: NSRegularExpression)]

    private static let url = try! NSRegularExpression(pattern: #"(?<![\w@])https?://[^\s<>"'`]+"#)
    private static let email = try! NSRegularExpression(pattern: #"[\w.%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+"#)
    private static let references = try! NSRegularExpression(pattern: [
        // owner/name#12
        #"(?<![\w/.-])([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)/([A-Za-z0-9._-]+)#([1-9][0-9]{0,9})(?![\w])"#,
        // GH-12
        #"(?<![\w-])GH-([1-9][0-9]{0,9})(?![\w])"#,
        // #12, but not `&#12;` or `C#12`
        #"(?<![\w/&#])#([1-9][0-9]{0,9})(?![\w])"#,
        // A commit ID: lowercase hex, not part of a word, a path or a host
        #"(?<![\w@/.-])([0-9a-f]{7,64})(?![\w@-]|\.\w)"#,
    ].joined(separator: "|"))

    public init(repository: GitHubRepository?, custom: [CustomAutolink] = []) {
        self.repository = repository
        customAutolinks = custom
        self.custom = custom.compactMap { autolink in
            guard !autolink.prefix.isEmpty, autolink.urlTemplate.contains("<num>") else { return nil }
            let key = autolink.isAlphanumeric ? "[A-Za-z0-9]+" : "[0-9]+"
            guard let pattern = try? NSRegularExpression(pattern: #"(?<![\w])"# + NSRegularExpression.escapedPattern(for: autolink.prefix) + "(\(key))(?![\\w])")
            else { return nil }
            return (autolink, pattern)
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.repository == rhs.repository && lhs.customAutolinks == rhs.customAutolinks
    }

    /// The links in `text`, in order and never overlapping.
    public func links(in text: String) -> [AutolinkMatch] {
        let whole = NSRange(text.startIndex..., in: text)
        var taken = Self.codeSpans(in: text)
        var links: [AutolinkMatch] = []
        func isFree(_ range: Range<String.Index>) -> Bool {
            !taken.contains { $0.overlaps(range) }
        }
        func add(_ range: Range<String.Index>, _ link: Autolink?) {
            taken.append(range)
            if let link {
                links.append(AutolinkMatch(range: range, link: link))
            }
        }
        for match in Self.url.matches(in: text, range: whole) {
            guard let found = Range(match.range, in: text), isFree(found) else { continue }
            let range = Self.trimmed(found, in: text)
            if !range.isEmpty, let url = URL(string: String(text[range])) {
                add(range, link(for: url))
            }
        }
        for match in Self.email.matches(in: text, range: whole) {
            if let range = Range(match.range, in: text), isFree(range) {
                add(range, nil)
            }
        }
        for (autolink, pattern) in custom {
            for match in pattern.matches(in: text, range: whole) {
                guard let range = Range(match.range, in: text), isFree(range), let key = Range(match.range(at: 1), in: text),
                      let url = URL(string: autolink.urlTemplate.replacingOccurrences(of: "<num>", with: String(text[key])))
                else { continue }
                add(range, .url(url))
            }
        }
        for match in Self.references.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text), isFree(range) else { continue }
            let group = { (index: Int) in Range(match.range(at: index), in: text).map { String(text[$0]) } }
            if let owner = group(1), let name = group(2), let number = group(3).flatMap(Int.init) {
                if repository != nil {
                    add(range, .reference(IssueReference(owner: owner, name: name, number: number)))
                }
            } else if let number = (group(4) ?? group(5)).flatMap(Int.init) {
                if let repository {
                    add(range, .reference(IssueReference(owner: repository.owner, name: repository.name, number: number)))
                }
            } else if let id = group(6), id.contains(where: \.isNumber), id.contains(where: \.isLetter) {
                add(range, .commit(id))
            }
        }
        return links.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// An issue's, a pull request's or a commit's page on the repository's host is a reference or a commit; anything
    /// else stays a URL.
    func link(for url: URL) -> Autolink {
        guard let repository, url.host()?.lowercased() == repository.host.lowercased() else { return .url(url) }
        let parts = url.path().split(separator: "/").map(String.init)
        guard parts.count >= 4 else { return .url(url) }
        if ["issues", "pull"].contains(parts[2]), let number = Int(parts[3]), number > 0 {
            return .reference(IssueReference(owner: parts[0], name: parts[1], number: number))
        }
        if parts[2] == "commit", parts[0].lowercased() == repository.owner.lowercased(), parts[1].lowercased() == repository.name.lowercased(),
           (7...64).contains(parts[3].count), parts[3].allSatisfy(\.isHexDigit) {
            return .commit(parts[3].lowercased())
        }
        return .url(url)
    }

    /// GitHub's rule for a URL in text: trailing punctuation isn't part of it, nor a `)` it doesn't open.
    static func trimmed(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var end = range.upperBound
        while end > range.lowerBound {
            let last = text[text.index(before: end)]
            if ".,:;!?*_~'\"".contains(last) {
                end = text.index(before: end)
            } else if last == ")", text[range.lowerBound..<end].count(where: { $0 == ")" }) > text[range.lowerBound..<end].count(where: { $0 == "(" }) {
                end = text.index(before: end)
            } else {
                break
            }
        }
        return range.lowerBound..<end
    }

    /// Text between a run of backticks and the next run of the same length, the runs too: Markdown's code spans, and
    /// fenced code blocks with them.
    static func codeSpans(in text: String) -> [Range<String.Index>] {
        var spans: [Range<String.Index>] = []
        var index = text.startIndex
        var open: (start: String.Index, length: Int)?
        while index < text.endIndex {
            guard text[index] == "`" else {
                index = text.index(after: index)
                continue
            }
            let start = index
            var length = 0
            while index < text.endIndex, text[index] == "`" {
                length += 1
                index = text.index(after: index)
            }
            if let current = open {
                if current.length == length {
                    spans.append(current.start..<index)
                    open = nil
                }
            } else {
                open = (start, length)
            }
        }
        return spans
    }
}
