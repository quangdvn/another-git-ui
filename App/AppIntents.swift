import AppIntents
import AppState
import GitHubAPI

/// A pull request for Shortcuts and Spotlight, suggested from the inbox.
struct PullRequestEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pull Request"
    static let defaultQuery = PullRequestEntityQuery()

    /// The pull request's `another-git-ui://pr/…` link, so a saved shortcut still opens it after it leaves the inbox.
    let id: String
    let title: String
    let subtitle: String

    init?(_ pullRequest: PullRequestSummary) {
        guard let link = DeepLink(pullRequest: pullRequest) else { return nil }
        id = link.url.absoluteString
        title = pullRequest.title
        subtitle = "\(pullRequest.repository) #\(pullRequest.number)"
    }

    init?(id: String) {
        guard let url = URL(string: id), case .pullRequest(let owner, let name, let number, let host) = DeepLink(url: url) else { return nil }
        self.id = id
        title = host.map { "\($0)/\(owner)/\(name) #\(number)" } ?? "\(owner)/\(name) #\(number)"
        subtitle = ""
    }

    var displayRepresentation: DisplayRepresentation {
        subtitle.isEmpty ? DisplayRepresentation(title: "\(title)") : DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }
}

struct PullRequestEntityQuery: EntityStringQuery {
    @Dependency private var model: AppModel

    func entities(for identifiers: [PullRequestEntity.ID]) async throws -> [PullRequestEntity] {
        let inbox = await model.inboxPullRequests.compactMap { PullRequestEntity($0.pullRequest) }
        return identifiers.compactMap { id in inbox.first { $0.id == id } ?? PullRequestEntity(id: id) }
    }

    func suggestedEntities() async throws -> [PullRequestEntity] {
        await model.inboxPullRequests.compactMap { PullRequestEntity($0.pullRequest) }
    }

    func entities(matching string: String) async throws -> [PullRequestEntity] {
        await model.pullRequests(matching: string).compactMap(PullRequestEntity.init)
    }
}

struct OpenPullRequestIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Pull Request"
    static let description = IntentDescription("Opens a pull request in Another Git UI.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Pull Request")
    var pullRequest: PullRequestEntity

    @Dependency private var model: AppModel

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$pullRequest)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = URL(string: pullRequest.id), let link = DeepLink(url: url) else {
            throw IntentFailure.message("That isn't a pull request link.")
        }
        switch await model.open(link) {
        case .opened:
            model.openMainWindow?()
            return .result()
        case .failed(let message):
            throw IntentFailure.message(message)
        case .confirmRepository:
            throw IntentFailure.message("That isn't a pull request link.")
        }
    }
}

struct ShowReviewRequestsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Review Requests"
    static let description = IntentDescription("Shows the pull requests waiting for your review in Another Git UI.")
    static let supportedModes: IntentModes = .foreground

    @Dependency private var model: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let count = await model.showReviewRequests() else {
            throw IntentFailure.message("Sign in with gh first, then check again in Setup.")
        }
        let dialog: IntentDialog = count == 1 ? "1 pull request is waiting for your review." : "\(count) pull requests are waiting for your review."
        return .result(value: count, dialog: dialog)
    }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case message(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .message(let message): "\(message)"
        }
    }
}

struct AnotherGitUIShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShowReviewRequestsIntent(),
            phrases: ["Show review requests in \(.applicationName)", "Show my reviews in \(.applicationName)"],
            shortTitle: "Review Requests",
            systemImageName: "eye"
        )
        AppShortcut(
            intent: OpenPullRequestIntent(),
            phrases: ["Open a pull request in \(.applicationName)", "Open \(\.$pullRequest) in \(.applicationName)"],
            shortTitle: "Open Pull Request",
            systemImageName: "arrow.triangle.pull"
        )
    }
}
