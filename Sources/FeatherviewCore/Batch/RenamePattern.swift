import Foundation

/// Output file names for batch conversion.
/// `{name}` = original base name, `{n}` = 1-based counter, `{n:3}` = counter zero-padded to 3 digits (at most 10),
/// `{date}` = date taken as YYYY-MM-DD, `{part}` = the frame, page or tile of an input with several outputs.
/// Any other text is kept as typed.
public struct RenamePattern: Equatable, Sendable {
    public let template: String

    public init(_ template: String) {
        self.template = template
    }

    /// Base name without extension. "/" and ":" are replaced so a name can't leave the output folder.
    /// `{date}` = `date` as YYYY-MM-DD (UTC-independent: the date as shot, local calendar); empty when nil.
    /// `{part}` = `part`, or `1` when nil (an input with a single output).
    public func baseName(original: String, index: Int, date: Date? = nil, part: String? = nil) -> String {
        // Counter first: an original name that happens to contain "{n}" must stay literal.
        let numbered = template.replacing(/\{n(?::(\d+))?\}/) { match in Self.counter(index, width: match.1) }
        let day = date.map {
            let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: $0)
            return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        } ?? ""
        let name = numbered
            .replacingOccurrences(of: "{part}", with: part ?? "1")
            .replacingOccurrences(of: "{date}", with: day)
            .replacingOccurrences(of: "{name}", with: original)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        // "." and ".." would name the output folder or its parent when there is no extension.
        return ["", ".", ".."].contains(name) ? original : name
    }

    /// `{n:width}`: `index` zero-padded to `width` digits, at most 10, so a typo like {n:99999999} can't build a huge name.
    static func counter(_ index: Int, width: Substring?) -> String {
        let digits = String(index)
        return String(repeating: "0", count: max(0, min(width.flatMap { Int($0) } ?? 0, 10) - digits.count)) + digits
    }
}
