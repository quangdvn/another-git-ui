import AppKit
import Diff
import GitHubAPI
import Highlight
import SwiftUI

/// Consecutive lines of one hunk, drawn as one selectable text so a selection can span lines (BF-02). A segment
/// ends at an inline thread or comment composer, which stay SwiftUI rows between segments, and after `maxRows`
/// rows, so the lazy stack still only builds what's on screen.
struct DiffSegment: Equatable {
    static let maxRows = 250

    var layout: DiffLayout
    /// The unified layout's lines.
    var lines: [DiffLine] = []
    /// The split layout's rows.
    var pairs: [SplitRow] = []
    /// Changed words by `DiffLine.id` (CR-02).
    var words: [Int: [Range<Int>]] = [:]

    var count: Int { layout == .unified ? lines.count : pairs.count }

    var id: String {
        let ids = layout == .unified ? lines.map(\.id) : pairs.map(\.id)
        return "\(layout.rawValue):\(ids.first ?? -1)-\(ids.last ?? -1)"
    }
}

/// A diff segment in SwiftUI: AppKit text views sized to the width SwiftUI offers.
struct DiffSegmentRows: NSViewRepresentable {
    let path: String
    let segment: DiffSegment
    let tokens: [Int: [SyntaxToken]]
    var onComment: ((ComposerTarget) -> Void)?
    var commentsOnNewSideOnly = false
    var onHistory: ((HistoryRequest) -> Void)?
    var offersLineHistory = true

    func makeNSView(context: Context) -> DiffSegmentView {
        DiffSegmentView()
    }

    func updateNSView(_ view: DiffSegmentView, context: Context) {
        view.show(path: path, segment: segment, tokens: tokens)
        view.setActions(
            onComment: onComment, commentsOnNewSideOnly: commentsOnNewSideOnly, onHistory: onHistory,
            offersLineHistory: offersLineHistory, editor: context.environment.editorOpener
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DiffSegmentView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 600
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}

/// Holds one text view (unified) or two side by side (split), and the VoiceOver elements for their lines.
final class DiffSegmentView: NSView {
    private(set) var textViews: [DiffTextView] = []
    private let divider = NSBox()
    /// What's drawn. A segment's ID repeats across diffs of the same file, as both of "Since my review"'s modes
    /// number lines from 0, so the lines themselves are compared.
    private var shown: (path: String, segment: DiffSegment, highlighted: Int)?
    private var layoutWidth: CGFloat = -1
    private var layoutHeight: CGFloat = 0
    private var lineElements: [DiffLineElement] = []

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = Palette.border
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Changed lines")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(path: String, segment: DiffSegment, tokens: [Int: [SyntaxToken]]) {
        let ids = segment.layout == .unified ? segment.lines.map(\.id) : segment.pairs.flatMap { [$0.left?.id, $0.right?.id].compactMap { $0 } }
        let highlighted = ids.filter { tokens[$0] != nil }.count
        if let shown, shown.highlighted == highlighted, shown.path == path, shown.segment == segment {
            return
        }
        shown = (path, segment, highlighted)
        let sides: [(DiffTextView.Side, [DiffLine?])] = switch segment.layout {
        case .unified: [(.unified, segment.lines.map { $0 })]
        case .split: [(.old, segment.pairs.map(\.left)), (.new, segment.pairs.map(\.right))]
        }
        while textViews.count > sides.count {
            textViews.removeLast().removeFromSuperview()
        }
        while textViews.count < sides.count {
            let view = DiffTextView()
            textViews.append(view)
            addSubview(view)
        }
        if sides.count == 2 {
            if divider.superview == nil { addSubview(divider) }
        } else {
            divider.removeFromSuperview()
        }
        for (view, (side, rows)) in zip(textViews, sides) {
            view.path = path
            view.show(rows: rows, side: side, tokens: tokens, words: segment.words)
        }
        lineElements = textViews.flatMap { view in
            view.rows.indices.compactMap { row in view.rows[row].map { DiffLineElement(textView: view, row: row, line: $0, parent: self) } }
        }
        layoutWidth = -1
        needsLayout = true
    }

    func setActions(
        onComment: ((ComposerTarget) -> Void)?, commentsOnNewSideOnly: Bool = false, onHistory: ((HistoryRequest) -> Void)?,
        offersLineHistory: Bool, editor: EditorOpener? = nil
    ) {
        for view in textViews {
            view.onComment = onComment
            view.commentsOnNewSideOnly = commentsOnNewSideOnly
            view.onHistory = onHistory
            view.offersLineHistory = offersLineHistory
            view.editor = editor
        }
    }

    /// Lays the text out for `width`. Split halves get the same height for each row, so pairs stay side by side
    /// when one of them wraps.
    func height(forWidth width: CGFloat) -> CGFloat {
        guard width != layoutWidth else { return layoutHeight }
        layoutWidth = width
        if textViews.count == 2 {
            let half = (width - 1) / 2
            let left = textViews[0]
            let right = textViews[1]
            left.setRowPadding([])
            right.setRowPadding([])
            _ = left.layOut(width: half)
            _ = right.layOut(width: half)
            let leftHeights = left.rowHeights
            let rightHeights = right.rowHeights
            let tallest = zip(leftHeights, rightHeights).map { max($0, $1) }
            left.setRowPadding(zip(tallest, leftHeights).map { $0 - $1 })
            right.setRowPadding(zip(tallest, rightHeights).map { $0 - $1 })
            layoutHeight = max(left.layOut(width: half), right.layOut(width: half))
        } else {
            layoutHeight = textViews.first?.layOut(width: width) ?? 0
        }
        return layoutHeight
    }

    override func layout() {
        super.layout()
        let height = height(forWidth: bounds.width)
        if textViews.count == 2 {
            let half = (bounds.width - 1) / 2
            textViews[0].frame = NSRect(x: 0, y: 0, width: half, height: height)
            divider.frame = NSRect(x: half, y: 0, width: 1, height: height)
            textViews[1].frame = NSRect(x: half + 1, y: 0, width: bounds.width - half - 1, height: height)
        } else {
            textViews.first?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        (lineElements as [Any]) + textViews
    }
}

/// One diff line for VoiceOver ("Added line 13: …"), with the line's context menu items as actions.
final class DiffLineElement: NSAccessibilityElement {
    private weak var textView: DiffTextView?
    private weak var parentView: NSView?
    private let row: Int

    init(textView: DiffTextView, row: Int, line: DiffLine, parent: NSView) {
        self.textView = textView
        self.parentView = parent
        self.row = row
        super.init()
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(SpokenDiffLine.label(line))
    }

    /// Read when asked, since commenting and the history are set after the lines are shown: Comment only where the line
    /// takes one (not in a commit's or a comparison's diff), and the history wherever the menu offers it (BF-14).
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let textView = textView
        let row = row
        // Accessibility calls arrive on the main thread.
        let (comments, history, editor) = MainActor.assumeIsolated {
            (textView?.commentTarget(row: row) != nil, textView?.historyRequest(row: row) != nil,
             textView.flatMap { view in view.editorLine(row: row).flatMap { view.editor?.title(line: $0) } })
        }
        var actions: [NSAccessibilityCustomAction] = []
        if comments {
            actions.append(NSAccessibilityCustomAction(name: "Comment on this line") { [weak textView] in
                MainActor.assumeIsolated { textView?.comment(onRow: row) ?? false }
            })
        }
        if history {
            actions.append(NSAccessibilityCustomAction(name: DiffTextView.lineHistoryTitle) { [weak textView] in
                MainActor.assumeIsolated { textView?.showHistory(ofRow: row) ?? false }
            })
        }
        if let editor {
            actions.append(NSAccessibilityCustomAction(name: editor) { [weak textView] in
                MainActor.assumeIsolated { textView?.openInEditor(row: row) ?? false }
            })
        }
        return actions
    }

    override func accessibilityFrame() -> NSRect {
        let textView = textView
        let row = row
        return MainActor.assumeIsolated {
            guard let textView, let window = textView.window else { return .zero }
            return window.convertToScreen(textView.convert(textView.rect(ofRow: row), to: nil))
        }
    }

    override func accessibilityParent() -> Any? {
        parentView
    }
}

/// Read-only code for one side of a segment. Only the code is text, so a copy holds just the code; the gutter
/// (line numbers and `+`/`−`) and the row tints are drawn around it.
final class DiffTextView: NSTextView {
    enum Side { case unified, old, new }

    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
    static let italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
    static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
    /// Space above and below each row, as the SwiftUI rows had.
    static let rowInset: CGFloat = 1
    static let trailingInset: CGFloat = 8

    private(set) var side: Side = .unified
    private(set) var rows: [DiffLine?] = []
    var path = ""
    var onComment: ((ComposerTarget) -> Void)? {
        didSet { updateCommentToolTips() }
    }
    /// Leaves the old side without comments ("Since my review", M9).
    var commentsOnNewSideOnly = false {
        didSet { if commentsOnNewSideOnly != oldValue { updateCommentToolTips() } }
    }
    var onHistory: ((HistoryRequest) -> Void)?
    var offersLineHistory = true
    /// Opens the checkout's file at a line (M8); nil where there's no checkout, as in a pull request.
    var editor: EditorOpener?

    /// Each row's characters, including its line break.
    private var rowRanges: [NSRange] = []
    /// Extra space under each row (split halves).
    private var rowPadding: [CGFloat] = []
    /// Each row's full-width rect, and its first line's used rect (for centering numbers), after `layOut`.
    private var rowRects: [NSRect] = []
    private var firstLineRects: [NSRect] = []
    private var hoveredRow: Int?
    private var hoverArea: NSTrackingArea?

    var gutterWidth: CGFloat { side == .unified ? LineNumber.width * 2 + 16 : LineNumber.width + 16 }

    override var textContainerOrigin: NSPoint { NSPoint(x: gutterWidth, y: 0) }

    init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        isRichText = false
        importsGraphics = false
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        selectedTextAttributes = [.backgroundColor: Palette.diffSelection]
        setAccessibilityLabel("Code")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static let tabInterval = 4 * (" " as NSString).size(withAttributes: [.font: font]).width
    static let rowStyle = paragraphStyle(padding: 0)

    /// The paragraph style for a row with `padding` extra points below it.
    static func paragraphStyle(padding: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = rowInset
        style.paragraphSpacing = rowInset + padding
        style.lineBreakMode = .byWordWrapping
        style.tabStops = []
        style.defaultTabInterval = tabInterval
        return style
    }

    func show(rows: [DiffLine?], side: Side, tokens: [Int: [SyntaxToken]], words: [Int: [Range<Int>]]) {
        self.side = side
        self.rows = rows
        let text = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: Palette.text, .paragraphStyle: Self.rowStyle]
        rowRanges = []
        for row in rows {
            let content = row?.text ?? ""
            let length = (content as NSString).length
            let part = NSMutableAttributedString(string: content + "\n", attributes: base)
            if let line = row {
                for token in tokens[line.id] ?? [] where token.range.lowerBound < length {
                    let range = NSRange(location: token.range.lowerBound, length: min(token.range.upperBound, length) - token.range.lowerBound)
                    part.addAttribute(.foregroundColor, value: token.kind.nsColor, range: range)
                    if token.kind == .comment {
                        part.addAttribute(.font, value: Self.italicFont, range: range)
                    }
                }
                let wordColor = line.kind == .addition ? Palette.diffAddedWord : Palette.diffRemovedWord
                for range in words[line.id] ?? [] where range.lowerBound < length && line.kind != .context {
                    part.addAttribute(.backgroundColor, value: wordColor, range: NSRange(location: range.lowerBound, length: min(range.upperBound, length) - range.lowerBound))
                }
            }
            rowRanges.append(NSRange(location: text.length, length: part.length))
            text.append(part)
        }
        textStorage?.setAttributedString(text)
        rowPadding = []
        rowRects = []
        firstLineRects = []
        hoveredRow = nil
    }

    /// Adds `padding[i]` points under row `i`; an empty array removes all padding.
    func setRowPadding(_ padding: [CGFloat]) {
        guard let textStorage, padding != rowPadding else { return }
        textStorage.beginEditing()
        for (row, range) in rowRanges.enumerated() {
            let extra = row < padding.count ? padding[row] : 0
            let current = row < rowPadding.count ? rowPadding[row] : 0
            if extra != current {
                textStorage.addAttribute(.paragraphStyle, value: extra == 0 ? Self.rowStyle : Self.paragraphStyle(padding: extra), range: range)
            }
        }
        textStorage.endEditing()
        rowPadding = padding
    }

    /// Lays the text out for a view `width` wide and returns its height.
    func layOut(width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        textContainer.size = NSSize(width: max(width - gutterWidth - Self.trailingInset, 40), height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        rowRects = []
        firstLineRects = []
        for range in rowRanges {
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = NSRect.null
            var first = NSRect.null
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, used, _, _, _ in
                if first.isNull {
                    first = used
                }
                rect = rect.union(fragment)
            }
            if rect.isNull {
                let y = rowRects.last?.maxY ?? 0
                rect = NSRect(x: 0, y: y, width: 0, height: Self.font.boundingRectForFont.height)
                first = rect
            }
            rowRects.append(NSRect(x: 0, y: rect.minY, width: width, height: rect.height))
            firstLineRects.append(NSRect(x: 0, y: first.minY, width: width, height: first.height))
        }
        updateCommentToolTips()
        needsDisplay = true
        return rowRects.last?.maxY ?? 0
    }

    /// The hover `+` is drawn rather than a control, so each row that takes a comment gets a tooltip rect where it
    /// appears (BF-08). AppKit doesn't retain a tooltip's owner, hence the static string.
    private static let commentToolTip: NSString = "Comment on this line"

    private func updateCommentToolTips() {
        removeAllToolTips()
        for row in firstLineRects.indices where commentTarget(row: row) != nil {
            addToolTip(commentButtonRect(row: row), owner: Self.commentToolTip, userData: nil)
        }
    }

    /// Each row's height, from the last layout.
    var rowHeights: [CGFloat] { rowRects.map(\.height) }

    func rect(ofRow row: Int) -> NSRect {
        row < rowRects.count ? NSRect(x: 0, y: rowRects[row].minY, width: bounds.width, height: rowRects[row].height) : .zero
    }

    func row(at point: NSPoint) -> Int? {
        rowRects.firstIndex { point.y >= $0.minY && point.y < $0.maxY }
    }

    // MARK: Drawing

    /// Row tints, then the gutter (numbers, `+`/`−`, the hover button), under the text and its selection.
    override func drawBackground(in rect: NSRect) {
        for (row, line) in rows.enumerated() where row < rowRects.count {
            let rowRect = self.rect(ofRow: row)
            guard rowRect.intersects(rect) else { continue }
            let (lineColor, gutterColor) = Self.colors(line)
            if let lineColor {
                lineColor.setFill()
                NSRect(x: gutterWidth, y: rowRect.minY, width: rowRect.width - gutterWidth, height: rowRect.height).fill(using: .sourceOver)
            }
            gutterColor.setFill()
            NSRect(x: 0, y: rowRect.minY, width: gutterWidth, height: rowRect.height).fill(using: .sourceOver)
            if let line {
                drawGutter(row: row, line: line)
            }
        }
    }

    static func colors(_ line: DiffLine?) -> (line: NSColor?, gutter: NSColor) {
        switch line?.kind {
        case .addition: (Palette.diffAddedLine, Palette.diffAddedGutter)
        case .deletion: (Palette.diffRemovedLine, Palette.diffRemovedGutter)
        case .context: (nil, Palette.diffContextGutter)
        case nil: (Palette.diffFiller, Palette.diffFiller)
        }
    }

    private func drawGutter(row: Int, line: DiffLine) {
        let first = firstLineRects[row]
        let numbers: [Int?] = switch side {
        case .unified: [line.oldLine, line.newLine]
        case .old: [line.oldLine]
        case .new: [line.newLine]
        }
        let numberColor = line.kind == .context ? Palette.textTertiary : Palette.textSecondary
        for (column, number) in numbers.enumerated() {
            guard let number else { continue }
            let string = NSAttributedString(string: String(number), attributes: [.font: Self.numberFont, .foregroundColor: numberColor])
            let size = string.size()
            string.draw(at: NSPoint(x: CGFloat(column + 1) * LineNumber.width - 6 - size.width, y: first.midY - size.height / 2))
        }
        let marker = NSAttributedString(string: line.kind.marker, attributes: [.font: Self.font, .foregroundColor: line.kind.markerNSColor])
        let markerSize = marker.size()
        marker.draw(at: NSPoint(x: gutterWidth - 16 + (16 - markerSize.width) / 2, y: first.midY - markerSize.height / 2))
        if line.hasNoNewline {
            drawNoNewlineMark(row: row)
        }
        if row == hoveredRow, commentTarget(row: row) != nil {
            drawCommentButton(in: commentButtonRect(row: row))
        }
    }

    private func drawNoNewlineMark(row: Int) {
        guard let layoutManager, let image = NSImage(systemSymbolName: "nosign", accessibilityDescription: "No newline at end of file") else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: rowRanges[row].location, length: max(rowRanges[row].length - 1, 0)), actualCharacterRange: nil)
        var end = NSRect(x: 0, y: rowRects[row].minY, width: 0, height: firstLineRects[row].height)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in end = used }
        let configured = image.withSymbolConfiguration(.init(pointSize: 9, weight: .regular)) ?? image
        let size = configured.size
        let tinted = NSImage(size: size, flipped: false) { bounds in
            configured.draw(in: bounds)
            Palette.danger.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: NSRect(x: gutterWidth + end.maxX + 4, y: end.midY - size.height / 2, width: size.width, height: size.height))
    }

    private func drawCommentButton(in rect: NSRect) {
        Palette.accentStrong.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        let plus = NSAttributedString(string: "+", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white])
        let size = plus.size()
        plus.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Commenting, the gutter and the context menu

    func commentTarget(row: Int) -> ComposerTarget? {
        guard onComment != nil, row < rows.count, let line = rows[row] else { return nil }
        let target = switch side {
        case .unified: ComposerTarget.unified(path: path, line: line)
        case .old: ComposerTarget(path: path, line: line, side: "LEFT")
        case .new: ComposerTarget(path: path, line: line, side: "RIGHT")
        }
        return commentsOnNewSideOnly && target?.side == "LEFT" ? nil : target
    }

    /// Opens a comment on `row`; false when that line can't take one.
    @discardableResult
    func comment(onRow row: Int) -> Bool {
        guard let target = commentTarget(row: row) else { return false }
        onComment?(target)
        return true
    }

    nonisolated static let lineHistoryTitle = "Show History of This Line"

    /// The line's history, where the context menu offers it.
    func historyRequest(row: Int) -> HistoryRequest? {
        guard offersLineHistory, onHistory != nil, row < rows.count, let line = rows[row] else { return nil }
        return .line(path, line)
    }

    /// Shows the history of `row`'s line; false when there's none to show.
    @discardableResult
    func showHistory(ofRow row: Int) -> Bool {
        guard let request = historyRequest(row: row), let onHistory else { return false }
        onHistory(request)
        return true
    }

    /// Where the editor opens `row`: its number on the new side, when the checkout has the file (M8).
    func editorLine(row: Int) -> Int? {
        guard let editor, row < rows.count, let line = rows[row]?.newLine, editor.canOpen(path) else { return nil }
        return line
    }

    /// Opens `row`'s line in the editor; false when it has no line there.
    @discardableResult
    func openInEditor(row: Int) -> Bool {
        guard let editor, let line = editorLine(row: row) else { return false }
        editor.open(path, line: line)
        return true
    }

    func commentButtonRect(row: Int) -> NSRect {
        let x = (side == .unified ? LineNumber.width * 2 : LineNumber.width) - 18
        return NSRect(x: x, y: firstLineRects[row].midY - 8, width: 16, height: 16)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        if row != hoveredRow {
            hoveredRow = row
            needsDisplay = true
        }
        if point.x < gutterWidth {
            NSCursor.arrow.set()
        } else {
            super.mouseMoved(with: event)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoveredRow != nil {
            hoveredRow = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.x < gutterWidth, let row = row(at: point) else {
            super.mouseDown(with: event)
            return
        }
        if commentTarget(row: row) != nil, commentButtonRect(row: row).insetBy(dx: -3, dy: -3).contains(point) {
            comment(onRow: row)
            return
        }
        // A click on a line number selects the line; with Shift, up to it.
        window?.makeFirstResponder(self)
        let range = rowRanges[row]
        let current = selectedRange()
        setSelectedRange(event.modifierFlags.contains(.shift) && current.length > 0 ? NSUnionRange(current, range) : range)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let menu = NSMenu()
        if selectedRange().length > 0 {
            let copy = NSMenuItem(title: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
            copy.target = self
            menu.addItem(copy)
        }
        if let row = row(at: point) {
            if let target = commentTarget(row: row) {
                menu.addItem(ClosureMenuItem("Comment on Line \(target.number)") { [weak self] in self?.onComment?(target) })
            }
            if let request = historyRequest(row: row), let onHistory {
                menu.addItem(ClosureMenuItem(Self.lineHistoryTitle) { onHistory(request) })
            }
            if let editor, let line = editorLine(row: row) {
                menu.addItem(ClosureMenuItem(editor.title(line: line)) { [weak self] in self?.openInEditor(row: row) })
            }
        }
        return menu.items.isEmpty ? nil : menu
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}

/// What VoiceOver reads for a diff line, such as "Added line 13: let x = 1".
enum SpokenDiffLine {
    nonisolated static func label(_ line: DiffLine) -> String {
        let text = line.text.trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : line.text
        return switch line.kind {
        case .addition: "Added line \(line.newLine ?? 0): \(text)"
        case .deletion: "Removed line \(line.oldLine ?? 0): \(text)"
        case .context: "Line \(line.newLine ?? line.oldLine ?? 0): \(text)"
        }
    }
}

extension SyntaxToken.Kind {
    var nsColor: NSColor {
        switch self {
        case .keyword: Palette.syntaxKeyword
        case .string: Palette.syntaxString
        case .comment: Palette.textTertiary
        case .number: Palette.syntaxNumber
        case .type: Palette.syntaxType
        case .function: Palette.syntaxFunction
        case .punctuation: Palette.textSecondary
        }
    }
}

extension DiffLine.Kind {
    var marker: String {
        switch self {
        case .addition: "+"
        case .deletion: "−"
        case .context: " "
        }
    }

    var markerNSColor: NSColor {
        switch self {
        case .addition: Palette.success
        case .deletion: Palette.danger
        case .context: Palette.textTertiary
        }
    }
}
