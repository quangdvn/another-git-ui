import AppState
import SwiftUI

/// The kinds of list-and-detail screens. Each keeps its own panes and divider position (CR-10).
enum PaneScreen: String {
    case inbox, repository, history, compare, stashes
}

/// Which panes a list-and-detail screen shows (CR-10).
enum PaneFocus: String, CaseIterable, Sendable {
    case both, list, detail

    /// Its item in the View menu.
    var title: String {
        switch self {
        case .both: "Show List and Detail"
        case .list: "Focus on List"
        case .detail: "Focus on Detail"
        }
    }
}

extension FocusedValues {
    /// The focus of the list-and-detail screen in front, for the View menu (CR-10).
    @Entry var paneFocus: Binding<PaneFocus>?
}

/// What the buttons in a pane need from the split around it (CR-10).
struct PaneControls: Equatable {
    let focus: PaneFocus
    let set: @MainActor (PaneFocus) -> Void

    /// Equal when the focus is. The split makes a new one each time it redraws, as it does on every step of a divider
    /// drag, and that alone shouldn't redraw the panes that read it.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.focus == rhs.focus
    }
}

extension EnvironmentValues {
    @Entry var paneControls: PaneControls?
}

extension SplitWidths {
    /// The slim button a hidden pane leaves at its edge (CR-10).
    static let rail: CGFloat = 16

    /// The list's width beside the detail: as dragged, within both sides' minimums (BF-05) and `maximum`.
    static func listWidth(_ width: Double, in total: CGFloat, maximum: CGFloat = .infinity) -> CGFloat {
        let upper = max(min(total - 1 - detail, maximum), list)
        return min(max(CGFloat(width), list), upper)
    }
}

/// A list beside its detail, with a divider to drag, where either side can be put away to give the other the whole
/// width (CR-10). Each kind of screen keeps its focus and divider position across launches. A hidden pane leaves the
/// view tree, as AppKit views in it would otherwise draw past the split's edges; the selection it showed lives in the
/// screen, so it comes back as it was.
struct FocusSplit<ListPane: View, DetailPane: View>: View {
    @AppStorage private var focus: PaneFocus
    @AppStorage private var listWidth: Double
    @State private var dragStart: CGFloat?
    @State private var draggedWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let screen: PaneScreen
    private let maxListWidth: CGFloat
    private let list: ListPane
    private let detail: DetailPane

    init(screen: PaneScreen, idealListWidth: Double, maxListWidth: CGFloat = .infinity, @ViewBuilder list: () -> ListPane, @ViewBuilder detail: () -> DetailPane) {
        _focus = AppStorage(wrappedValue: .both, SettingsKey.paneFocus(screen.rawValue))
        _listWidth = AppStorage(wrappedValue: idealListWidth, SettingsKey.paneListWidth(screen.rawValue))
        self.screen = screen
        self.maxListWidth = maxListWidth
        self.list = list()
        self.detail = detail()
    }

    var body: some View {
        GeometryReader { proxy in
            let width = draggedWidth ?? SplitWidths.listWidth(listWidth, in: proxy.size.width, maximum: maxListWidth)
            HStack(spacing: 0) {
                if focus == .detail {
                    rail("Show the list", systemImage: "chevron.right", edge: .trailing)
                }
                if focus != .detail {
                    list
                        .frame(minWidth: focus == .both ? width : 0, maxWidth: focus == .both ? width : .infinity, maxHeight: .infinity)
                }
                if focus == .both {
                    divider(width: width, total: proxy.size.width)
                }
                if focus != .list {
                    // A stable container: only its content changes with the selection (BF-05).
                    ZStack { detail }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if focus == .list {
                    rail("Show the detail", systemImage: "chevron.left", edge: .leading)
                }
            }
        }
        .environment(\.paneControls, PaneControls(focus: focus, set: change))
        .focusedSceneValue(\.paneFocus, Binding(get: { focus }, set: change))
    }

    private func change(_ new: PaneFocus) {
        guard new != focus else { return }
        uiLog.notice("panes: \(screen.rawValue, privacy: .public) shows \(new.rawValue, privacy: .public)")
        if reduceMotion {
            focus = new
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { focus = new }
        }
    }

    /// The slim button at the edge of a hidden pane, which brings it back. `edge` is where it meets the shown pane.
    private func rail(_ title: String, systemImage: String, edge: HorizontalEdge) -> some View {
        Button { change(.both) } label: {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(RailButtonStyle())
        .frame(width: SplitWidths.rail)
        .overlay(alignment: edge == .trailing ? .trailing : .leading) {
            Rectangle().fill(Theme.border).frame(width: 1)
        }
        .help("\(title) (⌥⌘0)")
        .accessibilityLabel(title)
    }

    private func divider(width: CGFloat, total: CGFloat) -> some View {
        Rectangle()
            .fill(Theme.border)
            .frame(width: 1)
            .overlay {
                // A grip wider than the line.
                Color.clear
                    .frame(width: 9)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStart ?? width
                                dragStart = start
                                draggedWidth = SplitWidths.listWidth(Double(start + value.translation.width), in: total, maximum: maxListWidth)
                            }
                            .onEnded { _ in
                                if let draggedWidth {
                                    listWidth = Double(draggedWidth)
                                }
                                draggedWidth = nil
                                dragStart = nil
                            }
                    )
            }
            // Above both panes, so the grip's halves over them still take the drag.
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("List width")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 20 : -20
                listWidth = Double(SplitWidths.listWidth(Double(width + step), in: total, maximum: maxListWidth))
            }
    }
}

private struct RailButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RailLabel(configuration: configuration)
    }
}

private struct RailLabel: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .foregroundStyle(isHovered ? Theme.text : Theme.textTertiary)
            // Not into the safe area: the content runs under the sidebar's glass, where the rail would spread.
            .background(configuration.isPressed ? Theme.border : isHovered ? Theme.surface : Theme.sunken, ignoresSafeAreaEdges: [])
            .onHover { isHovered = $0 }
    }
}

/// A detail header's buttons in a split (CR-10): one hides the list and brings it back, × closes the detail. Outside a
/// split they show nothing.
struct PaneButtons: View {
    @Environment(\.paneControls) private var controls

    var body: some View {
        if let controls {
            let isWide = controls.focus == .detail
            HStack(spacing: 2) {
                Button {
                    controls.set(isWide ? .both : .detail)
                } label: {
                    Image(systemName: isWide ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .help(isWide ? "Show the list beside this (⌥⌘0)" : "Hide the list to give this the whole width (⌥⌘2)")
                .accessibilityLabel(isWide ? "Show the list" : "Hide the list")
                Button {
                    controls.set(.list)
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .help("Close this to give the list the whole width (⌥⌘1)")
                .accessibilityLabel("Close")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize()
        }
    }
}

/// With the detail put away, a double-click in the list, or Return when the list has the keyboard focus, brings the
/// detail back beside it (CR-10).
struct ReopensDetail: ViewModifier {
    @Environment(\.paneControls) private var controls

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture(count: 2).onEnded { controls?.set(.both) }, including: isDetailHidden ? .all : .subviews)
            .onKeyPress(.return) {
                guard isDetailHidden else { return .ignored }
                controls?.set(.both)
                return .handled
            }
    }

    private var isDetailHidden: Bool {
        controls?.focus == .list
    }
}
