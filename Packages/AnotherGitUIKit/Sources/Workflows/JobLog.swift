import Foundation
import GitHubAPI

/// A finished job's log, cut into its steps (CR-20). Each log line starts with a UTC timestamp, and each step has a
/// start, so a line belongs to the last step that had started by then. Lines before the first step go to it.
public struct JobLog: Sendable, Equatable {
    public struct Section: Sendable, Equatable, Identifiable {
        public var step: Int
        public var name: String
        public var outcome: PullRequestDetail.Check.Outcome
        /// Without their timestamps. `##[group]` and `##[endgroup]` markers are dropped.
        public var lines: [String]

        public var id: Int { step }
    }

    public var jobID: Int
    public var sections: [Section]

    public init(jobID: Int, sections: [Section]) {
        self.jobID = jobID
        self.sections = sections
    }

    /// The step to open first: the first that failed, else the last one with lines.
    public var firstToShow: Section? {
        sections.first { $0.outcome == .failure } ?? sections.last { !$0.lines.isEmpty } ?? sections.first
    }

    public static func cut(_ log: String, jobID: Int, steps: [WorkflowJob.Step]) -> JobLog {
        // The downloaded log starts with a byte-order mark.
        var text = log.hasPrefix("\u{FEFF}") ? String(log.dropFirst()) : log
        if text.hasSuffix("\n") {
            text.removeLast()
        }
        let started = steps.filter { $0.startedAt != nil }.sorted { $0.number < $1.number }
        guard !started.isEmpty else {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).compactMap(Self.display)
            return JobLog(jobID: jobID, sections: [Section(step: 0, name: "Log", outcome: .neutral, lines: lines)])
        }
        // "2026-12-03T05:48:13": the same width and zone as the log's own timestamps, so text order is time order.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let starts = started.map { formatter.string(from: $0.startedAt!) }
        var buckets = Array(repeating: [String](), count: started.count)
        var current = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let stamp = line.prefix(19)
            if stamp.count == 19, stamp.dropFirst(4).first == "-" {
                while current + 1 < starts.count, starts[current + 1] <= stamp {
                    current += 1
                }
            }
            if let shown = display(line) {
                buckets[current].append(shown)
            }
        }
        let sections = started.enumerated().map { index, step in
            Section(step: step.number, name: step.name, outcome: step.outcome, lines: buckets[index])
        }
        return JobLog(jobID: jobID, sections: sections)
    }

    /// A line as shown: its timestamp removed, group markers dropped or turned into a heading.
    static func display<S: StringProtocol>(_ line: S) -> String? {
        var text = Substring(line)
        // "2026-12-03T05:48:13.8297320Z ", then the text (which can be empty).
        if text.count >= 20, text.dropFirst(4).first == "-", text.dropFirst(10).first == "T",
           let zone = text.prefix(32).firstIndex(of: "Z") {
            text = text[text.index(after: zone)...]
            if text.first == " " {
                text = text.dropFirst()
            }
        }
        if text.hasPrefix("##[endgroup]") {
            return nil
        }
        if text.hasPrefix("##[group]") {
            return "▸ " + text.dropFirst("##[group]".count)
        }
        for (marker, label) in [("##[error]", "Error: "), ("##[warning]", "Warning: "), ("##[notice]", "Notice: ")] where text.hasPrefix(marker) {
            return label + text.dropFirst(marker.count)
        }
        if text.hasSuffix("\r") {
            text = text.dropLast()
        }
        return String(text)
    }
}
