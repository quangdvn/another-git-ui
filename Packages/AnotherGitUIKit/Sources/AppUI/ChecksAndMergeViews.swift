import AppKit
import AppState
import GitHubAPI
import SwiftUI

/// An Actions job log: the last lines, since logs can run to megabytes.
struct JobLogView: View {
    static let lineLimit = 3000

    let store: PullRequestStore
    let check: PullRequestDetail.Check
    let close: () -> Void
    @State private var text: String?
    @State private var job: WorkflowJob?
    @State private var error: String?
    /// Set when an organization needs single sign-on for the token.
    @State private var authorizeURL: URL?
    @State private var omitted = 0
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CheckOutcomeIcon(outcome: check.outcome)
                Text(check.name)
                    .font(Theme.heading(17))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                if let url = check.url {
                    Button("Open on GitHub") { openURL(url) }
                        .buttonStyle(.glass)
                }
                if let text {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .buttonStyle(.glass)
                }
                Button("Done", action: close)
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accentStrong)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error {
                VStack(alignment: .leading, spacing: 10) {
                    ProblemNote(message: error, command: nil)
                    if let authorizeURL {
                        Button("Authorize…") { openURL(authorizeURL) }
                            .buttonStyle(.glass)
                    }
                }
                .padding(16)
                Spacer()
            } else if text == nil, let job, !job.isFinished {
                ScrollView {
                    // Ticks each second, so a running step's time keeps counting between refreshes.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        JobStepsList(job: job, now: context.date)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let text {
                if omitted > 0 {
                    Text("\(omitted) earlier lines aren't shown.")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                }
                JobLogText(text: text)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(Theme.canvas)
        .task {
            do {
                // A running job has no log yet (BF-19): follow its steps until it finishes. An unchanged answer is a free 304.
                var job = try await store.job(for: check)
                while !job.isFinished {
                    self.job = job
                    try await Task.sleep(for: .seconds(5))
                    job = try await store.job(for: check)
                }
                self.job = job
                let lines = try await store.jobLog(for: check).split(separator: "\n", omittingEmptySubsequences: false)
                omitted = max(0, lines.count - Self.lineLimit)
                text = lines.suffix(Self.lineLimit).joined(separator: "\n")
            } catch is CancellationError {
            } catch {
                (self.error, authorizeURL) = Self.problem(error)
            }
        }
    }

    /// What went wrong, in words, and the link that fixes it when there's one.
    static func problem(_ error: any Error) -> (String, URL?) {
        switch error as? GitHubError {
        case .ssoRequired(let url): ("An organization requires single sign-on for this token. Authorize it, then open the log again.", url)
        case .http(404, _): ("GitHub has no log for this job.", nil)
        default: (error.localizedDescription, nil)
        }
    }
}

/// A running job's steps, until its log exists (BF-19).
struct JobStepsList: View {
    let job: WorkflowJob
    var now: Date = .now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(job.status == .inProgress ? "The log is ready when the job finishes. Its steps so far:" : "The job hasn't started yet.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
            ForEach(job.steps) { step in
                HStack(spacing: 10) {
                    if step.status == .inProgress {
                        ProgressView().controlSize(.small).frame(width: 16).accessibilityLabel("Running")
                    } else {
                        CheckOutcomeIcon(outcome: step.outcome).frame(width: 16)
                    }
                    Text(step.name)
                        .foregroundStyle(step.status == .completed || step.status == .inProgress ? Theme.text : Theme.textTertiary)
                        .lineLimit(1)
                    Spacer()
                    if let duration = Self.duration(of: step, now: now) {
                        Text(duration)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// "2m 13s", up to now for a running step; nil before it starts.
    static func duration(of step: WorkflowJob.Step, now: Date) -> String? {
        seconds(of: step, now: now).map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)) }
    }

    static func seconds(of step: WorkflowJob.Step, now: Date) -> Int? {
        step.startedAt.map { max(0, Int((step.completedAt ?? now).timeIntervalSince($0))) }
    }
}

/// A job log in a read-only text view (BF-10). It wraps at the sheet's width, since one long line would otherwise make
/// the content tens of thousands of points wide, and opens at its end, at the left edge. TextKit 2 lays out only what's
/// on screen, and VoiceOver reads it as a text area, line by line.
struct JobLogText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> JobLogScrollView {
        JobLogScrollView()
    }

    func updateNSView(_ scrollView: JobLogScrollView, context: Context) {
        scrollView.show(text)
    }
}

final class JobLogScrollView: NSScrollView {
    let textView = NSTextView(usingTextLayoutManager: true)
    /// While the end is in view the log keeps it there, like a terminal (BF-17): TextKit 2 refines the height of text it
    /// hasn't laid out yet, and a resize rewraps it, so the end can move after a scroll. Scrolling away, by any means,
    /// stops that; scrolling back to the end starts it again.
    private(set) var keepsEnd = false
    /// A new log waits for its first layout in a window to scroll to its end.
    private var opensAtEnd = false
    private var isScrollingToEnd = false
    private var lastOrigin = NSPoint.zero

    init() {
        super.init(frame: .zero)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        backgroundColor = Palette.sunken
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.textColor = Palette.text
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityLabel("Job log")
        textView.postsFrameChangedNotifications = true
        contentView.postsBoundsChangedNotifications = true
        documentView = textView
        NotificationCenter.default.addObserver(self, selector: #selector(textViewResized), name: NSView.frameDidChangeNotification, object: textView)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func show(_ text: String) {
        guard textView.string != text else { return }
        textView.string = text
        // The caret at the end: whatever scrolls it into view, such as becoming first responder, keeps the end shown.
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        opensAtEnd = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Once the sheet has its size, so the end is where the wrapped text really ends.
        if opensAtEnd || keepsEnd {
            scrollToEnd()
        }
    }

    @objc private func textViewResized() {
        if opensAtEnd || keepsEnd {
            scrollToEnd()
        }
    }

    /// Any scroll that isn't the log's own: it keeps its end only if the end is still in view. A resize changes the clip
    /// view's size but not its origin, so it doesn't count.
    @objc private func scrolled() {
        let origin = contentView.bounds.origin
        defer { lastOrigin = origin }
        guard origin != lastOrigin, !isScrollingToEnd, !opensAtEnd else { return }
        keepsEnd = isAtEnd
    }

    var isAtEnd: Bool {
        documentVisibleRect.maxY >= textView.frame.height - 1
    }

    private func scrollToEnd() {
        guard !isScrollingToEnd, window != nil, bounds.width > 0 else { return }
        isScrollingToEnd = true
        defer { isScrollingToEnd = false }
        textView.scrollToEndOfDocument(nil)
        opensAtEnd = false
        keepsEnd = true
    }
}

/// Confirms a merge: the method (only those the repository allows), the merge state, and auto-merge.
struct MergeSheet: View {
    let store: PullRequestStore
    let close: () -> Void
    @State private var method: PullRequestDetail.MergeMethod = .squash
    @State private var isWorking = false

    var body: some View {
        let detail = store.detail
        VStack(alignment: .leading, spacing: 14) {
            Text("Merge pull request")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            if let detail {
                Text(verbatim: "#\(detail.number) \(detail.title)")
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    BranchChip(name: detail.headRef)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.textTertiary)
                    BranchChip(name: detail.baseRef)
                }
                MergeStateNote(status: detail.mergeStateStatus)
                if detail.mergeStateStatus == "BLOCKED", detail.viewerCanMergeAsAdmin {
                    Label("As an admin, you can merge anyway. This bypasses the branch's rules.", systemImage: "exclamationmark.shield")
                        .font(.callout)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Method", selection: $method) {
                    ForEach(detail.allowedMergeMethods, id: \.self) { method in
                        Text(Self.title(method)).tag(method)
                    }
                }
                .pickerStyle(.radioGroup)
                if store.isMerging {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Merging…").foregroundStyle(Theme.textSecondary)
                    }
                    .font(.callout)
                }
                if let error = store.actionError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if detail.autoMergeEnabled, detail.viewerCanDisableAutoMerge {
                        Button("Disable Auto-Merge") { run { await store.setAutoMerge(false, method: method) } }
                            .buttonStyle(.glass)
                    } else if detail.autoMergeAllowed, detail.viewerCanEnableAutoMerge, detail.mergeStateStatus != "CLEAN" {
                        Button("Enable Auto-Merge") { run { await store.setAutoMerge(true, method: method) } }
                            .buttonStyle(.glass)
                            .help("Merge automatically once required reviews and checks pass")
                    }
                    Spacer()
                    // A plain button, so only the confirmation stands out (BF-14).
                    Button("Cancel", action: close)
                        .keyboardShortcut(.cancelAction)
                    Button("Confirm \(Self.title(method))") { run { await store.merge(method) } }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accentStrong)
                        .disabled(isWorking || !detail.canMergeNow || !detail.allowedMergeMethods.contains(method))
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.canvas)
        .onAppear {
            if let detail {
                method = detail.defaultMergeMethod.flatMap { detail.allowedMergeMethods.contains($0) ? $0 : nil }
                    ?? detail.allowedMergeMethods.first ?? .squash
            }
        }
    }

    private func run(_ action: @escaping () async -> Bool) {
        Task {
            isWorking = true
            defer { isWorking = false }
            if await action() {
                close()
            }
        }
    }

    static func title(_ method: PullRequestDetail.MergeMethod) -> String {
        switch method {
        case .merge: "Merge commit"
        case .squash: "Squash and merge"
        case .rebase: "Rebase and merge"
        }
    }
}

/// What `mergeStateStatus` means for the person about to merge.
struct MergeStateNote: View {
    let status: String

    var body: some View {
        let (icon, color, text): (String, Color, String) = switch status {
        case "CLEAN": ("checkmark.circle.fill", Theme.success, "Ready to merge.")
        case "BLOCKED": ("hand.raised.fill", Theme.warning, "Blocked by required reviews or checks.")
        case "BEHIND": ("arrow.down.circle", Theme.warning, "The branch is behind its base; update it first if the base requires it.")
        case "DIRTY": ("exclamationmark.triangle.fill", Theme.danger, "There are conflicts to resolve before merging.")
        case "UNSTABLE": ("exclamationmark.circle", Theme.warning, "Some checks failed or are still running.")
        case "HAS_HOOKS": ("checkmark.circle", Theme.success, "Ready to merge; pre-receive hooks will run.")
        default: ("questionmark.circle", Theme.textTertiary, "GitHub is still working out whether this can merge.")
        }
        Label(text, systemImage: icon)
            .foregroundStyle(color)
            .font(.callout)
    }
}
