import Foundation

/// Someone who wrote commits on HEAD (M8), under the name and email the repository's `.mailmap` gives them.
public struct Contributor: Sendable, Equatable, Identifiable {
    public var name: String
    public var email: String
    public var commits: Int
    /// Their newest commit by author date, which looks up their GitHub picture, and its date.
    public var newestCommit: String
    public var newestDate: Date

    public init(name: String, email: String, commits: Int, newestCommit: String, newestDate: Date) {
        self.name = name
        self.email = email
        self.commits = commits
        self.newestCommit = newestCommit
        self.newestDate = newestDate
    }

    public var id: String { email.lowercased() }
}

extension Git {
    /// Everyone who wrote a commit on HEAD, most commits first, counted from one streamed walk of the history, so only
    /// the people are held. Their email tells them apart, after `.mailmap`; a repository without commits has none.
    public func contributors(in repository: Repository) async throws -> [Contributor] {
        let head = try await run(["rev-parse", "-q", "--verify", "HEAD"], in: repository, allowedExits: [1]).stdoutText
        guard !head.isEmpty else { return [] }
        var people: [String: Contributor] = [:]
        // A line a commit, its fields NUL-separated: a name or an email can't hold a newline.
        let log = stream(["log", "--use-mailmap", "--format=%H%x00%aN%x00%aE%x00%at", "HEAD", "--"], in: repository, timeout: .seconds(300))
        for try await line in log {
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 4 else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(fields[3]) ?? 0)
            let key = fields[2].lowercased()
            if var person = people[key] {
                person.commits += 1
                if date > person.newestDate {
                    person.name = String(fields[1])
                    person.email = String(fields[2])
                    person.newestCommit = String(fields[0])
                    person.newestDate = date
                }
                people[key] = person
            } else {
                people[key] = Contributor(name: String(fields[1]), email: String(fields[2]), commits: 1, newestCommit: String(fields[0]), newestDate: date)
            }
        }
        // A cancelled walk ends the loop without throwing.
        try Task.checkCancellation()
        return people.values.sorted {
            if $0.commits != $1.commits {
                return $0.commits > $1.commits
            }
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
