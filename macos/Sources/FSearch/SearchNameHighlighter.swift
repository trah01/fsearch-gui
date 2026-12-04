import AppKit
import Foundation

struct SearchHighlightSpec: Equatable {
    static let empty = SearchHighlightSpec(query: "", advancedName: "", advancedMatch: .contains)

    private static let ignoredPrefixes: Set<String> = [
        "in", "ext", "size", "mtime", "type", "kind", "re", "path"
    ]
    private static let truncatingParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    private let terms: [String]
    private let advancedLiteral: String?
    private let advancedMatch: FileNameMatch
    private let regexPattern: String?
    private let regex: NSRegularExpression?

    var isEmpty: Bool {
        terms.isEmpty && advancedLiteral == nil && regex == nil
    }

    init(query: String, advancedName: String, advancedMatch: FileNameMatch) {
        self.terms = Self.extractTerms(from: query)
        self.advancedMatch = advancedMatch
        if advancedName.isEmpty {
            self.advancedLiteral = nil
            self.regexPattern = nil
            self.regex = nil
        } else if advancedMatch == .regularExpression {
            self.advancedLiteral = nil
            self.regexPattern = advancedName
            self.regex = try? NSRegularExpression(pattern: advancedName, options: [.caseInsensitive])
        } else {
            self.advancedLiteral = advancedName
            self.regexPattern = nil
            self.regex = nil
        }
    }

    static func == (lhs: SearchHighlightSpec, rhs: SearchHighlightSpec) -> Bool {
        lhs.terms == rhs.terms
            && lhs.advancedLiteral == rhs.advancedLiteral
            && lhs.advancedMatch == rhs.advancedMatch
            && lhs.regexPattern == rhs.regexPattern
    }

    func attributedName(_ name: String, selected: Bool, font: NSFont) -> NSAttributedString {
        let baseColor = selected ? AppAppearance.nativeOnResultSelection : AppAppearance.nativeText
        let attributed = NSMutableAttributedString(
            string: name,
            attributes: [
                .font: font,
                .foregroundColor: baseColor,
                .paragraphStyle: Self.truncatingParagraphStyle
            ]
        )
        guard !isEmpty, !name.isEmpty else { return attributed }

        let ranges = matchedRanges(in: name)
        guard !ranges.isEmpty else { return attributed }

        let highlightAttributes: [NSAttributedString.Key: Any]
        if selected {
            highlightAttributes = [
                .font: NSFont.systemFont(ofSize: font.pointSize, weight: .bold),
                .foregroundColor: AppAppearance.nativeOnResultSelection,
                .backgroundColor: AppAppearance.nativeSelectionHighlight
            ]
        } else {
            highlightAttributes = [
                .font: NSFont.systemFont(ofSize: font.pointSize, weight: .semibold),
                .foregroundColor: AppAppearance.nativeAccent,
                .backgroundColor: AppAppearance.nativeAccentHighlight
            ]
        }

        for range in ranges {
            attributed.addAttributes(highlightAttributes, range: range)
        }
        return attributed
    }

    private func matchedRanges(in text: String) -> [NSRange] {
        let nsText = text as NSString
        let fullLength = nsText.length
        guard fullLength > 0 else { return [] }

        var raw: [NSRange] = []

        for term in terms {
            appendAllOccurrences(of: term, in: nsText, fullLength: fullLength, into: &raw)
        }

        if let literal = advancedLiteral {
            let fullRange = NSRange(location: 0, length: fullLength)
            switch advancedMatch {
            case .contains:
                appendAllOccurrences(of: literal, in: nsText, fullLength: fullLength, into: &raw)
            case .prefix:
                let found = nsText.range(of: literal, options: [.caseInsensitive, .anchored], range: fullRange)
                if found.location != NSNotFound, found.length > 0 { raw.append(found) }
            case .suffix:
                let found = nsText.range(of: literal, options: [.caseInsensitive, .anchored, .backwards], range: fullRange)
                if found.location != NSNotFound, found.length > 0 { raw.append(found) }
            case .exact:
                if nsText.caseInsensitiveCompare(literal) == .orderedSame { raw.append(fullRange) }
            case .regularExpression:
                break
            }
        }

        if let regex {
            let fullRange = NSRange(location: 0, length: fullLength)
            for match in regex.matches(in: text, options: [], range: fullRange) where match.range.length > 0 {
                raw.append(match.range)
            }
        }

        guard raw.count > 1 else { return raw }
        raw.sort { $0.location == $1.location ? $0.length > $1.length : $0.location < $1.location }

        var merged: [NSRange] = []
        merged.reserveCapacity(raw.count)
        for range in raw {
            if let last = merged.last, range.location <= last.upperBound {
                let end = max(last.upperBound, range.upperBound)
                merged[merged.count - 1] = NSRange(location: last.location, length: end - last.location)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private func appendAllOccurrences(of term: String, in nsText: NSString, fullLength: Int, into ranges: inout [NSRange]) {
        var cursor = 0
        while cursor < fullLength {
            let found = nsText.range(of: term, options: [.caseInsensitive], range: NSRange(location: cursor, length: fullLength - cursor))
            guard found.location != NSNotFound, found.length > 0 else { break }
            ranges.append(found)
            cursor = found.location + found.length
        }
    }

    private static func extractTerms(from query: String) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var rawTokens: [String] = []
        var current = ""
        var activeQuote: Character?

        for char in trimmed {
            if let quote = activeQuote {
                if char == quote {
                    activeQuote = nil
                } else {
                    current.append(char)
                }
            } else if char == "\"" || char == "'" {
                activeQuote = char
            } else if char.isWhitespace {
                if !current.isEmpty {
                    rawTokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { rawTokens.append(current) }

        var seen = Set<String>()
        var result: [String] = []

        for token in rawTokens {
            guard token != "AND", token != "OR", token != "NOT" else { continue }
            guard !token.hasPrefix("-"), !token.hasPrefix("!") else { continue }

            var candidate = token
            if let colon = candidate.firstIndex(of: ":") {
                let prefix = candidate[..<colon].lowercased()
                let remainder = String(candidate[candidate.index(after: colon)...])
                if prefix == "name" {
                    candidate = remainder
                } else if ignoredPrefixes.contains(prefix) {
                    continue
                }
            }

            for segment in candidate.split(whereSeparator: { $0 == "*" || $0 == "?" }) {
                let piece = String(segment)
                guard !piece.isEmpty else { continue }
                let key = piece.lowercased()
                if seen.insert(key).inserted {
                    result.append(piece)
                }
            }
        }

        return result.sorted { $0.count > $1.count }
    }
}
