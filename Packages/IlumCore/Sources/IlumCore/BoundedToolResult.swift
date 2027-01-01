import Foundation

/// Shortens an already authorized `file.readText` result that is too large for
/// the model context. It never re-reads the file or changes the granted scope.
enum BoundedToolResult {
    static let warningCode = "content_limited_by_context"
    /// A shorter excerpt is not useful; the explicit budget error is kept instead.
    static let minimumContentBytes = 256

    /// Returns the longest whole-character prefix accepted by `fits`, or nil when
    /// this is not a shrinkable result or even the minimum excerpt is rejected.
    static func shrink(_ event: ToolHistoryEvent, fits: (ToolHistoryEvent) throws -> Bool) rethrows -> ToolHistoryEvent? {
        guard event.status == .success, event.tool == ReadTextFileTool.descriptor.name,
              case .object(let fields)? = event.data,
              case .string(let content)? = fields["content"] else { return nil }

        var low = minimumContentBytes
        var high = content.utf8.count - 1
        var best: ToolHistoryEvent?
        while low <= high {
            let middle = low + (high - low) / 2
            let candidate = limited(event, fields: fields, content: content, maxBytes: middle)
            if try fits(candidate) {
                best = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }

    /// Cuts before the character that crosses the limit, so the result never
    /// contains a partial UTF-8 sequence or a split grapheme cluster.
    static func prefix(of content: String, maxBytes: Int) -> String {
        guard content.utf8.count > maxBytes else { return content }
        var end = content.utf8.index(content.startIndex, offsetBy: max(0, maxBytes))
        while end > content.startIndex, end.samePosition(in: content.unicodeScalars) == nil {
            end = content.utf8.index(before: end)
        }
        let scalarEnd = end
        // Bounded: one pathological cluster must not turn this into a full scan.
        for _ in 0..<64 where end > content.startIndex {
            if end.samePosition(in: content) != nil { return String(content[..<end]) }
            end = content.unicodeScalars.index(before: end)
        }
        return end == content.startIndex ? "" : String(content.unicodeScalars[..<scalarEnd])
    }

    private static func limited(
        _ event: ToolHistoryEvent, fields: [String: JSONValue], content: String, maxBytes: Int
    ) -> ToolHistoryEvent {
        let text = prefix(of: content, maxBytes: maxBytes)
        let byteCount = JSONValue.number(Double(text.utf8.count))
        var data = fields
        data["content"] = .string(text)
        data["byteCount"] = byteCount
        data["truncated"] = .bool(true)
        var metadata = event.metadata
        metadata["bytesRead"] = byteCount
        metadata["truncated"] = .bool(true)
        let warning = ToolWarning(
            code: warningCode,
            message: "Only the first \(text.utf8.count) bytes of this file are included because the rest does not fit in the model context window. Tell the user that the answer covers only this beginning of the file."
        )
        return ToolHistoryEvent(
            status: event.status, callID: event.callID, providerCallID: event.providerCallID,
            tool: event.tool, version: event.version, arguments: event.arguments,
            data: .object(data), warnings: event.warnings + [warning], metadata: metadata,
            detail: event.detail, assistantContext: event.assistantContext
        )
    }
}
