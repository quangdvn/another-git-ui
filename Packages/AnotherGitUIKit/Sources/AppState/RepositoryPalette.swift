import Foundation
import GitEngine

/// What ⌘K asked the repository's view to show (M8); the serial tells two requests for the same place apart.
public struct PaletteRequest: Sendable, Equatable {
    public let target: RepositoryPaletteTarget
    public let serial: Int
}

extension RepositoryStore {
    /// What ⌘K finds in the repository at once (M8): its views, and the branches the header offers.
    public var paletteItems: [PaletteItem] {
        guard info != nil else { return [] }
        var items = [PaletteItem.view(.jumpToHead, in: repository), .view(.searchHistory, in: repository)]
        if let branches {
            items += (branches.local + branches.remote).map { PaletteItem.branch($0, in: repository) }
        }
        return items
    }

    /// What joins once the palette is open (M8): the tags and files, read with git in about 80 ms each on git/git,
    /// and the loaded commits, which can be tens of thousands after a deep jump.
    public func readPaletteItems() async -> [PaletteItem] {
        guard let info else { return [] }
        let commits = rows.map(\.commit)
        let started = ContinuousClock.now
        async let tags = git.tags(in: info.repository)
        async let files = git.trackedFiles(in: info.repository)
        let readTags = (try? await tags) ?? []
        let readFiles = (try? await files) ?? []
        log.notice("palette: read \(readTags.count, privacy: .public) tags, \(readFiles.count, privacy: .public) files in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        return await Self.paletteItems(tags: readTags, commits: commits, files: readFiles, in: repository)
    }

    /// Made off the main actor.
    nonisolated static func paletteItems(tags: [Tag], commits: [Commit], files: [String], in repository: Repository) async -> [PaletteItem] {
        tags.map { PaletteItem.tag($0, in: repository) } + commits.map { PaletteItem.commit($0, in: repository) } + files.map { PaletteItem.file($0, in: repository) }
    }

    /// The commit an ID names, when git has one, for a query the loaded history doesn't answer (M8).
    public func paletteCommit(_ text: String) async -> PaletteItem? {
        guard let info, (4...64).contains(text.count), text.allSatisfy(\.isHexDigit),
              let id = try? await git.commit(for: .revision(text.lowercased()), in: info),
              let commit = try? await git.log(info.repository, walk: [id, "--"], limit: 1).first
        else {
            return nil
        }
        return .commit(commit, in: repository)
    }

    /// Asks the repository's view to show a place ⌘K chose.
    public func request(_ target: RepositoryPaletteTarget) {
        paletteRequests += 1
        paletteRequest = PaletteRequest(target: target, serial: paletteRequests)
    }

    /// The place asked for, once: the view takes it when it's shown, even if it was made again since the request. It
    /// waits until the repository is read, since an editor's link can ask before then (M8), and a blame or a history
    /// made earlier wouldn't know the repository on GitHub.
    public func takePaletteRequest() -> RepositoryPaletteTarget? {
        guard info != nil, let request = paletteRequest else { return nil }
        paletteRequest = nil
        return request.target
    }
}
