import Foundation

/// Splits a byte stream into records. Empty records between separators are kept;
/// a trailing separator doesn't produce an empty final record.
public struct RecordSplitter: Sendable {
    public let separator: UInt8
    private var pending = Data()

    public init(separator: UInt8) {
        self.separator = separator
    }

    /// Appends a chunk and returns the records it completes.
    public mutating func append(_ chunk: Data) -> [Data] {
        pending.append(chunk)
        var records: [Data] = []
        var start = pending.startIndex
        while let end = pending[start...].firstIndex(of: separator) {
            records.append(Data(pending[start..<end]))
            start = pending.index(after: end)
        }
        pending = Data(pending[start...])
        return records
    }

    /// Returns the bytes after the last separator, if any.
    public mutating func finish() -> Data? {
        defer { pending = Data() }
        return pending.isEmpty ? nil : pending
    }
}
