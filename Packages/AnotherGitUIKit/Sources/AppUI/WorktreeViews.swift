import AppKit
import AppState
import GitEngine
import GitHubAPI
import SwiftUI

/// The first editor found among the usual ones; Finder when there's none.
enum Editor {
    static let bundleIDs = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4", "com.apple.dt.Xcode"]

    static var installed: (name: String, url: URL)? {
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return (url.deletingPathExtension().lastPathComponent, url)
            }
        }
        return nil
    }

    static var name: String { installed?.name ?? "Finder" }

    static func open(_ folder: URL) {
        if let editor = installed {
            NSWorkspace.shared.open([folder], withApplicationAt: editor.url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            reveal(folder)
        }
    }

    static func reveal(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}

/// Checks a pull request out into a detached worktree, after showing the commands it will run.
struct CheckOutSheet: View {
    let model: AppModel
    let pullRequest: PullRequestSummary
    let done: () -> Void
    @State private var plan: CheckOutPlan?
    @State private var result: URL?
    @State private var error: String?
    @State private var isRunning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "Check out #\(pullRequest.number) in a worktree")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            if let result {
                Text("The pull request is checked out, detached, at:")
                    .foregroundStyle(Theme.textSecondary)
                CommandChip(result.path, copyLabel: "Copy path")
                HStack {
                    Button("Reveal in Finder") { Editor.reveal(result) }
                        .buttonStyle(.glass)
                    Button("Open in \(Editor.name)") { Editor.open(result) }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accentStrong)
                    Spacer()
                    Button("Done", action: done)
                        .keyboardShortcut(.defaultAction)
                }
            } else if let plan {
                Text("This fetches the pull request's head and checks it out in a folder of its own. It creates no branch or tag, and your current checkout stays as it is.")
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(plan.commands, id: \.self) { CommandChip($0) }
                if let error {
                    ProblemNote(message: error, command: nil)
                }
                HStack {
                    Spacer()
                    Button("Cancel", action: done)
                        .keyboardShortcut(.cancelAction)
                    Button("Check Out") { run(plan) }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accentStrong)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isRunning)
                    if isRunning {
                        ProgressView().controlSize(.small)
                    }
                }
            } else if let error {
                ProblemNote(message: error, command: nil)
                HStack {
                    Spacer()
                    Button("Close", action: done)
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(24)
        .frame(width: 600)
        .background(Theme.canvas)
        .task {
            do {
                plan = try await model.checkOutPlan(for: pullRequest)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func run(_ plan: CheckOutPlan) {
        isRunning = true
        error = nil
        Task {
            defer { isRunning = false }
            do {
                result = try await model.checkOut(plan)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Under the repository header: "Optimize…" when a commit-graph would speed up the history, and the pull request
/// worktrees the app made. Both change the repository only after a confirmation that names the command.
struct RepositoryNotices: View {
    let store: RepositoryStore
    @State private var confirmsOptimize = false
    @State private var removing: Worktree?
    @State private var confirmsRemoval = false

    var body: some View {
        if store.needsCommitGraph || !store.worktrees.isEmpty {
            HStack(spacing: 12) {
                if store.needsCommitGraph {
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .foregroundStyle(Theme.warning)
                    Text("This history has no commit-graph, so it loads slower than it could.")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Optimize…") { confirmsOptimize = true }
                        .disabled(store.isOptimizing)
                    if store.isOptimizing {
                        ProgressView().controlSize(.small)
                    }
                }
                Spacer()
                if !store.worktrees.isEmpty {
                    Menu {
                        ForEach(store.worktrees) { worktree in
                            Menu(URL(fileURLWithPath: worktree.path).lastPathComponent) {
                                Button("Reveal in Finder") { Editor.reveal(URL(fileURLWithPath: worktree.path)) }
                                Button("Open in \(Editor.name)") { Editor.open(URL(fileURLWithPath: worktree.path)) }
                                Divider()
                                Button("Remove…", role: .destructive) {
                                    removing = worktree
                                    confirmsRemoval = true
                                }
                            }
                        }
                    } label: {
                        Label(store.worktrees.count == 1 ? "1 worktree" : "\(store.worktrees.count) worktrees", systemImage: "square.stack.3d.up")
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Theme.sunken.opacity(0.6))
            .confirmationDialog("Optimize this repository?", isPresented: $confirmsOptimize) {
                Button("Optimize") { Task { await store.optimize() } }
            } message: {
                Text("Runs `\(store.optimizeCommand)`. It only adds files under .git that speed up reading the history.")
            }
            .confirmationDialog("Remove this worktree?", isPresented: $confirmsRemoval, presenting: removing) { worktree in
                Button("Remove", role: .destructive) { Task { await store.removeWorktree(worktree) } }
            } message: { worktree in
                Text("Runs `\(Git.commandLine(["worktree", "remove", "--force", worktree.path]))`. Uncommitted changes in it are lost.")
            }
        }
    }
}
