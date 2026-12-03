import AppState
import GitEngine
import SwiftUI

/// What the repository header's Jump control needs (M7).
struct JumpControl {
    /// The default branch's name, such as `origin/main`, for the merge base's label.
    var defaultBranch: String?
    /// Why the last jump went nowhere.
    var problem: JumpProblem?
    /// Changes with each jump that lands, which closes the panel.
    var serial: Int
    var jump: (JumpTarget) -> Void
}

/// "Jump…" (⌘J): HEAD, its upstream, its merge base with the default branch, or a SHA, ref or date.
struct JumpButton: View {
    let control: JumpControl
    @State private var isPresented = false

    var body: some View {
        Button("Jump…", systemImage: "arrow.down.to.line") { isPresented = true }
            .buttonStyle(.glass)
            .keyboardShortcut("j")
            .help("Jump to HEAD, its upstream, a commit, a ref or a date (⌘J)")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                JumpPanel(control: control)
            }
            .onChange(of: control.serial) {
                isPresented = false
            }
    }
}

struct JumpPanel: View {
    let control: JumpControl
    @State private var text = ""
    /// A problem shows only for a jump asked here, not one left over from before the panel opened.
    @State private var asked = false
    @State private var isUnreadable = false
    @FocusState private var isFieldFocused: Bool

    init(control: JumpControl, asked: Bool = false) {
        self.control = control
        _asked = State(initialValue: asked)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Jump to")
                .font(Theme.heading(16))
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                Button("HEAD") { go(.head) }
                Button("Upstream") { go(.upstream) }
                    .help("The commit the checked-out branch tracks")
                Button(control.defaultBranch.map { "Merge base with \($0)" } ?? "Merge base") { go(.mergeBase) }
                    .help("Where HEAD's history meets the default branch")
            }
            .buttonStyle(.glass)
            TextField("A SHA, branch or tag, or a date such as 2026-12-01", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit(submit)
                .onChange(of: text) {
                    isUnreadable = false
                }
            if isUnreadable {
                ProblemNote(message: "Type one SHA, branch or tag, or a date such as 2026-12-01.", command: nil)
            } else if asked, let problem = control.problem {
                ProblemNote(message: problem.message, command: problem.command)
            }
        }
        .padding(16)
        .frame(width: 400, alignment: .leading)
        .onAppear {
            isFieldFocused = true
        }
    }

    private func submit() {
        guard let target = JumpTarget(text: text) else {
            isUnreadable = !text.trimmingCharacters(in: .whitespaces).isEmpty
            return
        }
        go(target)
    }

    private func go(_ target: JumpTarget) {
        asked = true
        control.jump(target)
    }
}
