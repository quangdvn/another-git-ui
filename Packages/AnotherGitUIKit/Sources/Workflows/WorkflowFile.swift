import Foundation
import SwiftTreeSitter
import TreeSitterYAML

/// The jobs of a GitHub Actions workflow file, as far as a run's graph needs them (CR-20): each job's ID, its display
/// name, the jobs it needs, and whether it fans out with a matrix or calls another workflow.
public struct WorkflowFile: Sendable, Equatable {
    public struct Job: Sendable, Equatable, Identifiable {
        public var id: String
        /// The job's `name:`, which may hold expressions such as `${{ matrix.os }}`. Without it, GitHub shows the ID.
        public var name: String?
        public var needs: [String]
        public var hasMatrix: Bool
        /// A reusable workflow the job calls (`uses:`), whose jobs GitHub lists as `<job> / <called job>`.
        public var uses: String?

        public init(id: String, name: String? = nil, needs: [String] = [], hasMatrix: Bool = false, uses: String? = nil) {
            self.id = id
            self.name = name
            self.needs = needs
            self.hasMatrix = hasMatrix
            self.uses = uses
        }

        /// What GitHub shows for the job, before a matrix's values or a called job's name are added.
        public var title: String { name ?? id }
    }

    public var name: String?
    /// In the file's order.
    public var jobs: [Job]

    public init(name: String? = nil, jobs: [Job]) {
        self.name = name
        self.jobs = jobs
    }

    /// Nil when the text isn't a workflow with a `jobs` mapping, or isn't YAML at all.
    public static func parse(_ text: String) -> WorkflowFile? {
        let parser = Parser()
        guard (try? parser.setLanguage(tree_sitter_yaml())) != nil,
              let tree = parser.parse(text),
              let root = tree.rootNode
        else {
            return nil
        }
        let source = text as NSString
        let reader = Reader(source: source)
        // stream → document → block_node → block_mapping
        guard let document = reader.children(of: root).first(where: { $0.nodeType == "document" }),
              let top = reader.mapping(reader.children(of: document).last),
              let jobs = reader.mapping(reader.value(of: "jobs", in: top))
        else {
            return nil
        }
        let parsed: [Job] = reader.pairs(of: jobs).compactMap { key, value in
            guard let body = reader.mapping(value) else { return Job(id: key) }
            let strategy = reader.mapping(reader.value(of: "strategy", in: body))
            return Job(
                id: key,
                name: reader.scalar(reader.value(of: "name", in: body)),
                needs: reader.list(reader.value(of: "needs", in: body)),
                hasMatrix: strategy.map { reader.value(of: "matrix", in: $0) != nil } ?? false,
                uses: reader.scalar(reader.value(of: "uses", in: body))
            )
        }
        return WorkflowFile(name: reader.scalar(reader.value(of: "name", in: top)), jobs: parsed)
    }
}

/// Walks tree-sitter-yaml's tree: mappings (`block_mapping`, `flow_mapping`), sequences and scalars, through the
/// `block_node` and `flow_node` wrappers that also carry anchors and tags.
private struct Reader {
    let source: NSString

    func children(of node: Node) -> [Node] {
        (0..<node.namedChildCount).compactMap { node.namedChild(at: $0) }
    }

    func text(_ node: Node) -> String {
        let range = node.range
        guard range.location != NSNotFound, NSMaxRange(range) <= source.length else { return "" }
        return source.substring(with: range)
    }

    /// The content inside `block_node` or `flow_node`, after any anchor or tag.
    func content(_ node: Node?) -> Node? {
        guard let node else { return nil }
        switch node.nodeType {
        case "block_node", "flow_node":
            return content(children(of: node).last { $0.nodeType != "anchor" && $0.nodeType != "tag" })
        default:
            return node
        }
    }

    func mapping(_ node: Node?) -> Node? {
        guard let node = content(node), node.nodeType == "block_mapping" || node.nodeType == "flow_mapping" else { return nil }
        return node
    }

    /// Keys in order, with their value nodes (nil for `key:` with nothing after it).
    func pairs(of mapping: Node) -> [(String, Node?)] {
        children(of: mapping).compactMap { pair in
            guard pair.nodeType == "block_mapping_pair" || pair.nodeType == "flow_pair",
                  let key = scalar(pair.child(byFieldName: "key"))
            else {
                return nil
            }
            return (key, pair.child(byFieldName: "value"))
        }
    }

    func value(of key: String, in mapping: Node) -> Node? {
        pairs(of: mapping).first { $0.0 == key }?.1
    }

    func scalar(_ node: Node?) -> String? {
        guard let node = content(node) else { return nil }
        switch node.nodeType {
        case "plain_scalar":
            return text(node).trimmingCharacters(in: .whitespacesAndNewlines)
        case "double_quote_scalar", "single_quote_scalar":
            let raw = text(node)
            guard raw.count >= 2 else { return raw }
            let inner = String(raw.dropFirst().dropLast())
            return node.nodeType == "single_quote_scalar"
                ? inner.replacingOccurrences(of: "''", with: "'")
                : inner.replacingOccurrences(of: "\\\"", with: "\"")
        case "block_scalar":
            // `|` or `>` followed by the lines.
            return text(node).split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
                .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            return nil
        }
    }

    /// A sequence of scalars, in either style, or a single scalar as a one-item list (`needs: build`).
    func list(_ node: Node?) -> [String] {
        guard let node = content(node) else { return [] }
        switch node.nodeType {
        case "flow_sequence":
            return children(of: node).compactMap { scalar($0) }
        case "block_sequence":
            return children(of: node).compactMap { item in
                scalar(children(of: item).last)
            }
        default:
            return scalar(node).map { [$0] } ?? []
        }
    }
}
