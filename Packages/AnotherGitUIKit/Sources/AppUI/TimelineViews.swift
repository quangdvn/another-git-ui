import AppState
import Charts
import GitEngine
import SwiftUI

/// Commits over time, a row per person, each a dot as big as its change (M8). A click on a dot opens its commit.
/// The marks don't change while the pointer moves: the hover ring and its tip are drawn over them.
struct TimelinePlot: View, Equatable {
    let commits: [TimelineCommit]
    /// Those in `span`: a mark outside the x domain would still be drawn, over the names.
    let shown: [TimelineCommit]
    let layout: TimelineLayout
    /// The dates the chart spans (`TimelineLayout.span`).
    let span: ClosedRange<Date>
    let open: (TimelineCommit) -> Void

    init(commits: [TimelineCommit], open: @escaping (TimelineCommit) -> Void) {
        let span = TimelineLayout.span(of: commits.map(\.date))
        let shown = commits.filter { $0.date >= span.lowerBound }
        self.commits = commits
        self.span = span
        self.shown = shown
        layout = TimelineLayout(shown)
        self.open = open
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.commits == rhs.commits
    }

    var body: some View {
        // Rows are numbers, the top one highest, so each name sits level with its dots; lines go between rows.
        let count = layout.rows.count
        Chart(shown) { commit in
            PointMark(x: .value("Date", commit.date), y: .value("Person", Self.y(layout.rowIndex(of: commit), of: count)))
                .symbolSize(TimelineLayout.dotArea(commit.size))
                .foregroundStyle(Theme.accent.opacity(0.55))
                .accessibilityLabel(commit.subject)
                .accessibilityValue(Self.spoken(commit))
        }
        .chartYScale(domain: -0.5...(Double(count) - 0.5))
        // Room at both ends, so the oldest and newest dots aren't cut in half.
        .chartXScale(domain: span, range: .plotDimension(padding: 16))
        .chartYAxis {
            AxisMarks(values: (0...count).map { Double($0) - 0.5 }) { _ in
                AxisGridLine()
                    .foregroundStyle(Theme.border)
            }
            AxisMarks(preset: .extended, position: .leading, values: (0..<count).map(Double.init)) { value in
                AxisValueLabel {
                    if let y = value.as(Double.self), let index = Self.index(y, of: count) {
                        Text(layout.rows[index].title)
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine()
                    .foregroundStyle(Theme.border.opacity(0.6))
                AxisValueLabel()
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .chartOverlay { proxy in
            TimelineHover(proxy: proxy, commits: shown, layout: layout, open: open)
        }
        .frame(height: CGFloat(layout.rows.count) * 34 + 36)
    }

    /// A row's place on the chart: the top row, 0, is highest.
    nonisolated static func y(_ index: Int, of count: Int) -> Double {
        Double(count - 1 - index)
    }

    /// The row at a place on the chart, or nil past the rows.
    nonisolated static func index(_ y: Double, of count: Int) -> Int? {
        let index = count - 1 - Int(y.rounded())
        return (0..<count).contains(index) ? index : nil
    }

    static func spoken(_ commit: TimelineCommit) -> String {
        let lines = commit.size.added + commit.size.deleted
        return "\(commit.authorName), \(commit.date.formatted(date: .abbreviated, time: .omitted)), \(lines == 1 ? "1 line" : "\(lines.formatted()) lines") changed"
    }
}

/// The pointer's side of the chart: the dot under it gets a ring and a tip, and a click opens it.
private struct TimelineHover: View {
    let proxy: ChartProxy
    let commits: [TimelineCommit]
    let layout: TimelineLayout
    let open: (TimelineCommit) -> Void
    @State private var hovered: TimelineCommit?

    var body: some View {
        GeometryReader { geometry in
            let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        if case .active(let location) = phase {
                            hovered = nearest(to: location, in: plot)
                        } else {
                            hovered = nil
                        }
                    }
                    .onTapGesture { location in
                        if let commit = nearest(to: location, in: plot) {
                            open(commit)
                        }
                    }
                if let hovered, let point = point(of: hovered, in: plot) {
                    let diameter = TimelineLayout.dotArea(hovered.size).squareRoot() + 6
                    Circle()
                        .strokeBorder(Theme.accentStrong, lineWidth: 2)
                        .frame(width: diameter, height: diameter)
                        .position(point)
                        .allowsHitTesting(false)
                    TimelineTip(commit: hovered)
                        .position(x: min(max(point.x, plot.minX + TimelineTip.width / 2), plot.maxX - TimelineTip.width / 2),
                                  y: point.y > plot.minY + 60 ? point.y - 36 : point.y + 36)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func point(of commit: TimelineCommit, in plot: CGRect) -> CGPoint? {
        guard let x = proxy.position(forX: commit.date), (0...plot.width).contains(x),
              let y = proxy.position(forY: TimelinePlot.y(layout.rowIndex(of: commit), of: layout.rows.count))
        else {
            return nil
        }
        return CGPoint(x: plot.minX + x, y: plot.minY + y)
    }

    /// The commit whose dot is under `location`, the nearest when dots overlap. Only the row under the pointer is
    /// searched.
    private func nearest(to location: CGPoint, in plot: CGRect) -> TimelineCommit? {
        guard plot.contains(location), let y = proxy.value(atY: location.y - plot.minY, as: Double.self),
              let row = TimelinePlot.index(y, of: layout.rows.count)
        else {
            return nil
        }
        var best: (commit: TimelineCommit, distance: CGFloat)?
        for commit in commits where layout.rowIndex(of: commit) == row {
            guard let center = point(of: commit, in: plot) else { continue }
            let distance = hypot(center.x - location.x, center.y - location.y)
            if distance <= TimelineLayout.dotArea(commit.size).squareRoot() / 2 + 4, distance < best?.distance ?? .infinity {
                best = (commit, distance)
            }
        }
        return best?.commit
    }
}

/// What a hovered dot is: the commit's subject, who, when and how much.
struct TimelineTip: View {
    static let width: CGFloat = 320
    let commit: TimelineCommit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(commit.subject)
                .font(.callout)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Text("\(commit.authorName) · \(commit.date.formatted(date: .abbreviated, time: .shortened)) · +\(commit.size.added) −\(commit.size.deleted)")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(width: Self.width, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).stroke(Theme.border))
    }
}

/// A timeline with what it covers above it, and how to read it below.
struct TimelineSection: View {
    let commits: [TimelineCommit]
    let caption: String
    let hint: String
    let open: (TimelineCommit) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                TimelinePlot(commits: commits, open: open)
                    .equatable()
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(20)
        }
    }

    /// "HEAD's 130 commits, Dec 1 – 4, 2026", or "HEAD's newest 2,000 commits, …" when there are more, and how many
    /// older ones are left off the chart (`TimelineLayout.span`).
    static func caption(_ commits: [TimelineCommit], whose: String, isTruncated: Bool) -> String {
        guard !commits.isEmpty else { return "" }
        let span = TimelineLayout.span(of: commits.map(\.date))
        let count = commits.count == 1 ? "1 commit" : "\(commits.count.formatted()) commits"
        let before = commits.count { $0.date < span.lowerBound }
        let older = before == 0 ? "" : before == 1 ? ". 1 dated earlier isn't drawn" : ". \(before.formatted()) dated earlier aren't drawn"
        return "\(whose) \(isTruncated ? "newest " : "")\(count), \((span.lowerBound..<span.upperBound).formatted(date: .abbreviated, time: .omitted))\(older)"
    }
}

/// The repository's Timeline tab (M8): HEAD's newest commits.
struct TimelineTabView: View {
    let store: RepositoryStore
    let open: (TimelineCommit) -> Void

    var body: some View {
        if let commits = store.timeline {
            if commits.isEmpty {
                TabPlaceholder(text: "No commits yet")
            } else {
                TimelineSection(commits: commits, caption: TimelineSection.caption(commits, whose: "HEAD's", isTruncated: store.timelineIsTruncated),
                                hint: "A dot's size is how many lines its commit changed. Click one to show it in History.", open: open)
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.timeline])
        }
    }
}
