import AppKit
import AppState
import GitHubAPI
import SwiftUI
import Workflows

/// A GitHub Actions run in the app (CR-20): its jobs as a graph that follows the run while it goes on, and the
/// selected job's steps and log, cut by step.
struct WorkflowRunView: View {
    let store: WorkflowRunStore
    let close: () -> Void
    @State private var selectedStep: Int?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(16)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let graph = store.graph {
                RunGraphView(graph: graph, selectedJobID: store.selectedJobID) { id in
                    Task { await store.select(id) }
                }
                .frame(height: min(max(RunGraphView.contentHeight(graph), 140), 380))
                Rectangle().fill(Theme.border).frame(height: 1)
                WorkflowJobPanel(store: store, selectedStep: $selectedStep)
                    .frame(minHeight: 260)
            } else if let error = store.errorMessage {
                ProblemNote(message: error, command: nil)
                    .padding(16)
                Spacer()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 960, minHeight: 640)
        .background(Theme.canvas)
        .task { await store.follow() }
        .onChange(of: store.log?.jobID) {
            selectedStep = store.log?.firstToShow?.step
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if let run = store.run {
                JobStateIcon(state: RunState.of(run))
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(run.name)
                            .font(Theme.heading(19))
                            .foregroundStyle(Theme.text)
                            .accessibilityLabel("\(run.name), \(JobStateIcon.label(RunState.of(run)))")
                        Text(verbatim: "#\(run.number)" + (run.attempt > 1 ? " · attempt \(run.attempt)" : ""))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    // Ticks each second, so a running run's time counts up between refreshes.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(Self.subtitle(run, jobs: store.jobs, now: context.date))
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
            } else {
                Text("Workflow run")
                    .font(Theme.heading(19))
                    .foregroundStyle(Theme.text)
            }
            Spacer()
            if let url = store.run?.url {
                Button("Open on GitHub") { openURL(url) }
                    .buttonStyle(.glass)
            }
            Button("Done", action: close)
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .keyboardShortcut(.cancelAction)
        }
    }

    /// "fix: merge through merge-async · pull request · fix/merge-async · 4m 12s"
    static func subtitle(_ run: WorkflowRun, jobs: [WorkflowJob], now: Date) -> String {
        var parts = [run.title, run.event.replacingOccurrences(of: "_", with: " ")]
        if let branch = run.branch {
            parts.append(branch)
        }
        let starts = jobs.compactMap(\.startedAt)
        if let start = starts.min() ?? run.startedAt {
            let end = run.isFinished ? (jobs.compactMap(\.completedAt).max() ?? run.updatedAt ?? now) : now
            parts.append(Duration.seconds(max(0, Int(end.timeIntervalSince(start)))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The run as a whole, for its header.
enum RunState {
    static func of(_ run: WorkflowRun) -> JobState {
        JobState(WorkflowJob(id: run.id, name: run.name, status: run.status, conclusion: run.conclusion))
    }
}

/// Jobs in columns by how far down `needs:` they are, with a line from each job to the ones that need it.
struct RunGraphView: View {
    let graph: RunGraph
    let selectedJobID: Int?
    let select: (Int) -> Void

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 56) {
                ForEach(graph.columns.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(graph.columns[column]) { node in
                            RunNodeView(node: node, selectedJobID: selectedJobID, select: select)
                                .anchorPreference(key: NodeBounds.self, value: .bounds) { [node.id: $0] }
                        }
                    }
                }
            }
            .padding(24)
            // Behind the cards, so a line that skips a column passes under the jobs in it.
            .backgroundPreferenceValue(NodeBounds.self) { bounds in
                if graph.hasEdges {
                    let selected = graph.nodes.first { $0.jobs.contains { $0.id == selectedJobID } }?.id
                    GeometryReader { proxy in
                        // The selected job's lines stand out, so they can be followed through a big run's many lines.
                        ZStack {
                            edges(bounds, proxy) { $0 != selected && $1 != selected }
                                .stroke(Theme.textTertiary.opacity(selected == nil ? 0.6 : 0.3), lineWidth: 1.5)
                            edges(bounds, proxy) { $0 == selected || $1 == selected }
                                .stroke(Theme.accentStrong, lineWidth: 2)
                        }
                    }
                }
            }
        }
        .accessibilityLabel(graph.hasEdges ? "Jobs, in the order they run" : "Jobs")
    }

    /// A curve from each needed job to the job that needs it, for the pairs `include` accepts.
    private func edges(_ bounds: [String: Anchor<CGRect>], _ proxy: GeometryProxy, include: (String, String) -> Bool) -> Path {
        Path { path in
            for node in graph.nodes {
                for need in node.needs where include(need, node.id) {
                    guard let from = bounds[need], let to = bounds[node.id] else { continue }
                    let start = CGPoint(x: proxy[from].maxX, y: proxy[from].minY + RunNodeView.rowHeight / 2)
                    let end = CGPoint(x: proxy[to].minX, y: proxy[to].minY + RunNodeView.rowHeight / 2)
                    let bend = max(24, (end.x - start.x) / 2)
                    path.move(to: start)
                    path.addCurve(to: end, control1: CGPoint(x: start.x + bend, y: start.y), control2: CGPoint(x: end.x - bend, y: end.y))
                }
            }
        }
    }
}

extension RunGraphView {
    /// The tallest column's height: each job a row, each group a header row too, plus the spacing and padding.
    static func contentHeight(_ graph: RunGraph) -> CGFloat {
        let columns = graph.columns.map { column in
            column.reduce(CGFloat(0)) { height, node in
                let rows = node.isGroup ? 1 + max(node.jobs.count, 0) : 1
                return height + CGFloat(rows) * RunNodeView.rowHeight + CGFloat(rows - 1) + 14
            }
        }
        return (columns.max() ?? 0) - 14 + 48
    }
}

struct NodeBounds: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// One job, or a box with the jobs of a matrix or a called workflow.
struct RunNodeView: View {
    static let rowHeight: CGFloat = 36

    let node: RunGraph.Node
    let selectedJobID: Int?
    let select: (Int) -> Void

    var body: some View {
        let selected = node.jobs.contains { $0.id == selectedJobID }
        VStack(alignment: .leading, spacing: 0) {
            if node.isGroup {
                HStack(spacing: 8) {
                    JobStateIcon(state: node.state)
                    Text(node.title)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(node.jobs.isEmpty ? "Pending" : "\(node.jobs.count) \(node.jobs.count == 1 ? "job" : "jobs")")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(height: Self.rowHeight)
                .padding(.horizontal, 12)
                .accessibilityElement(children: .combine)
                ForEach(node.jobs) { job in
                    Rectangle().fill(Theme.border).frame(height: 1)
                    JobRowButton(job: job, title: job.name, isSelected: job.id == selectedJobID, select: select)
                }
            } else if let job = node.jobs.first {
                JobRowButton(job: job, title: node.title, isSelected: job.id == selectedJobID, select: select)
            } else {
                HStack(spacing: 8) {
                    JobStateIcon(state: .pending)
                    Text(node.title)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Pending")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(height: Self.rowHeight)
                .padding(.horizontal, 12)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(width: 250, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? Theme.accentStrong : Theme.border, lineWidth: selected ? 2 : 1)
        )
    }
}

/// A job's row in the graph: its state, name and time. One VoiceOver element; Return or a click opens it below.
struct JobRowButton: View {
    let job: WorkflowJob
    let title: String
    let isSelected: Bool
    let select: (Int) -> Void

    var body: some View {
        let state = JobState(job)
        // GitHub gives a skipped job the same start and end, and shows it no time.
        let duration = job.status == .completed && state != .skipped
            ? JobDuration.text(start: job.startedAt, end: job.completedAt, now: .now) : nil
        Button { select(job.id) } label: {
            HStack(spacing: 8) {
                JobStateIcon(state: state)
                Text(title)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if job.status == .inProgress {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(JobDuration.text(start: job.startedAt, end: nil, now: context.date) ?? "")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                } else if let duration {
                    Text(duration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(height: RunNodeView.rowHeight)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isSelected ? Theme.accentStrong.opacity(0.12) : .clear)
        .accessibilityLabel("\(title), \(JobStateIcon.label(state))")
        .accessibilityValue(job.status == .inProgress ? JobDuration.text(start: job.startedAt, end: nil, now: .now) ?? "" : duration ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

enum JobDuration {
    /// "3m 12s", up to now while it runs; nil before it starts.
    static func text(start: Date?, end: Date?, now: Date) -> String? {
        guard let start else { return nil }
        let seconds = max(0, Int((end ?? now).timeIntervalSince(start)))
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}

struct JobStateIcon: View {
    let state: JobState

    var body: some View {
        Group {
            if state == .running {
                // Hidden from VoiceOver: inside a button it would take over the row's role. The label says "running".
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                let (symbol, color) = Self.symbol(state)
                Image(systemName: symbol).foregroundStyle(color)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(Self.label(state))
    }

    static func symbol(_ state: JobState) -> (String, Color) {
        switch state {
        case .succeeded: ("checkmark.circle.fill", Theme.success)
        case .failed: ("xmark.circle.fill", Theme.danger)
        case .running: ("circle.dotted", Theme.warning)
        case .waiting: ("hand.raised.circle", Theme.warning)
        case .queued, .pending: ("clock", Theme.textTertiary)
        case .cancelled: ("stop.circle", Theme.textTertiary)
        case .skipped: ("arrow.uturn.right.circle", Theme.textTertiary)
        }
    }

    static func label(_ state: JobState) -> String {
        switch state {
        case .succeeded: "succeeded"
        case .failed: "failed"
        case .running: "running"
        case .waiting: "waiting for approval"
        case .queued: "queued"
        case .pending: "pending"
        case .cancelled: "cancelled"
        case .skipped: "skipped"
        }
    }
}

/// The selected job: its steps on the left, the chosen step's log on the right.
struct WorkflowJobPanel: View {
    let store: WorkflowRunStore
    @Binding var selectedStep: Int?

    var body: some View {
        if let job = store.selectedJob {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        JobStateIcon(state: JobState(job))
                            .accessibilityHidden(true)
                        Text(job.name)
                            .font(Theme.heading(16))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .accessibilityLabel("\(job.name), \(JobStateIcon.label(JobState(job)))")
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(job.steps) { step in
                                    stepRow(step, hasLog: store.log?.jobID == job.id, now: context.date)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(width: 320, alignment: .leading)
                Rectangle().fill(Theme.border).frame(width: 1)
                logView(job)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Text("Select a job to see its steps and log.")
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func stepRow(_ step: WorkflowJob.Step, hasLog: Bool, now: Date) -> some View {
        let state = JobState(WorkflowJob(id: step.number, name: step.name, status: step.status, conclusion: step.conclusion))
        let isSelected = hasLog && step.number == (selectedStep ?? store.log?.firstToShow?.step)
        // Only a step with lines opens, as on GitHub: a skipped step prints nothing.
        let hasLines = hasLog && store.log?.sections.contains { $0.step == step.number && !$0.lines.isEmpty } == true
        return Button { selectedStep = step.number } label: {
            HStack(spacing: 8) {
                JobStateIcon(state: state)
                Text(step.name)
                    .foregroundStyle(step.status == .completed || step.status == .inProgress ? Theme.text : Theme.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if state != .skipped, let duration = JobDuration.text(start: step.startedAt, end: step.completedAt, now: now) {
                    Text(duration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasLines)
        .background(isSelected ? Theme.accentStrong.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("\(step.name), \(JobStateIcon.label(state))")
    }

    @ViewBuilder
    private func logView(_ job: WorkflowJob) -> some View {
        if !job.isFinished {
            Text(job.status == .inProgress ? "The log is ready when the job finishes." : "The job hasn't started yet.")
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let log = store.log, log.jobID == job.id {
            let section = log.sections.first { $0.step == selectedStep } ?? log.firstToShow
            if let section, section.lines.isEmpty {
                Text(section.outcome == .skipped ? "This step was skipped." : "This step printed nothing.")
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                JobLogText(text: section?.lines.joined(separator: "\n") ?? "")
            }
        } else if let error = store.logError {
            ProblemNote(message: error, command: nil)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
