import Foundation
import GitEngine
import Testing
@testable import AppState

@Suite struct AutolinksTests {
    static let linker = Autolinker(repository: GitHubRepository(host: "github.com", owner: "octo", name: "hello"),
                                   custom: [CustomAutolink(prefix: "ABC-", urlTemplate: "https://tracker.example.com/browse/ABC-<num>")])

    /// Each link as its text and what it leads to.
    static func links(_ text: String, _ linker: Autolinker = linker) -> [String] {
        linker.links(in: text).map { match in
            let target = switch match.link {
            case .reference(let reference): "\(reference.owner)/\(reference.name)#\(reference.number)"
            case .commit(let id): "commit \(id)"
            case .url(let url): url.absoluteString
            }
            return "\(text[match.range]) → \(target)"
        }
    }

    @Test(arguments: [
        ("feat: the graph opens at HEAD (#106)", ["#106 → octo/hello#106"]),
        ("#12 fixes it\n# A heading\n  #13, then GH-7", ["#12 → octo/hello#12", "#13 → octo/hello#13", "GH-7 → octo/hello#7"]),
        ("Ports octo/other#3 and octo/hello#4.", ["octo/other#3 → octo/other#3", "octo/hello#4 → octo/hello#4"]),
        ("Not C#12, &#12;, abc#12, #12abc, #0 or path/to/file#12", []),
        ("`#12` and ``a `#13` b`` stay code; #14 doesn't\n```\n#15\n```", ["#14 → octo/hello#14"]),
        ("See https://github.com/octo/hello/pull/5.", ["https://github.com/octo/hello/pull/5 → octo/hello#5"]),
        ("(https://github.com/octo/other/issues/9#issuecomment-1)", ["https://github.com/octo/other/issues/9#issuecomment-1 → octo/other#9"]),
        ("Docs: https://example.com/a_(b), and (https://example.com/c).", ["https://example.com/a_(b) → https://example.com/a_(b)", "https://example.com/c → https://example.com/c"]),
        ("https://github.com/octo/hello/commit/1a2b3c4d and https://github.com/octo/other/commit/1a2b3c4d",
         ["https://github.com/octo/hello/commit/1a2b3c4d → commit 1a2b3c4d", "https://github.com/octo/other/commit/1a2b3c4d → https://github.com/octo/other/commit/1a2b3c4d"]),
        ("Signed-off-by: Ada <ada1234fab@example.com>; mail ada@example.com#12", []),
        ("Reverts 1a2b3c4d5e6f. Not deadbeef, 20261203, path/1a2b3c4, 1a2b3c4.example or ABCDEF12", ["1a2b3c4d5e6f → commit 1a2b3c4d5e6f"]),
        ("Closes ABC-123, not xABC-1 or ABC-x", ["ABC-123 → https://tracker.example.com/browse/ABC-123"]),
    ])
    func findsWhatGitHubLinks(text: String, expected: [String]) {
        #expect(Self.links(text) == expected)
    }

    /// Without a GitHub remote, there's no repository for a number: only URLs, commits and custom patterns link.
    @Test func withoutARepositoryNumbersStayText() {
        let linker = Autolinker(repository: nil, custom: [CustomAutolink(prefix: "T-", urlTemplate: "https://t.example/<num>", isAlphanumeric: true)])

        #expect(Self.links("#12, GH-3 and octo/other#3; 1a2b3c4 and T-a1 at https://example.com", linker)
            == ["1a2b3c4 → commit 1a2b3c4", "T-a1 → https://t.example/a1", "https://example.com → https://example.com"])
    }
}
