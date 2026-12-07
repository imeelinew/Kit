import AppKit

/// Search emphasis for clipboard list titles and preview bodies: literal substrings, plus Mandarin
/// pinyin hits mapped back onto the matching Chinese characters.
enum SearchHighlight {
    static let highlightColor = NSColor.controlAccentColor.withAlphaComponent(0.32)

    static func nsAttributed(
        _ string: String, query: String, font: NSFont, foreground: NSColor = .labelColor
    ) -> NSAttributedString {
        let output = NSMutableAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: foreground])
        apply(to: output, query: query)
        NerdSymbolsFont.applyFallback(to: output, baseFont: font)
        return output
    }

    /// Adds search emphasis without rebuilding an AppKit attributed string when query is empty.
    static func applying(to attributed: NSAttributedString, query: String) -> NSAttributedString {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, attributed.length > 0 else { return attributed }
        let ranges = matchingRanges(source: attributed.string, needle: needle)
        guard !ranges.isEmpty else { return attributed }
        let output = NSMutableAttributedString(attributedString: attributed)
        paint(ranges, onto: output)
        return output
    }

    static func apply(to output: NSMutableAttributedString, query: String) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, output.length > 0 else { return }
        let ranges = matchingRanges(source: output.string, needle: needle)
        guard !ranges.isEmpty else { return }
        paint(ranges, onto: output)
    }

    static func matchingRanges(source: String, query: String) -> [Range<String.Index>] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled, !needle.isEmpty, !source.isEmpty else { return [] }
        return matchingRanges(source: source, needle: needle)
    }

    private static func matchingRanges(source: String, needle: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        if needle.utf8.allSatisfy({ $0 < 0x80 }), source.utf8.allSatisfy({ $0 < 0x80 }) {
            let needleBytes = needle.utf8.map { ($0 >= 65 && $0 <= 90) ? ($0 + 32) : $0 }
            let nCount = needleBytes.count
            let sUTF8 = source.utf8
            let sCount = sUTF8.count
            if nCount > 0, nCount <= sCount {
                let first = needleBytes[0]
                var copy = source
                var offsets: [Int] = []
                copy.withUTF8 { bytes in
                    var i = 0
                    let limit = sCount - nCount
                    while i <= limit {
                        let b = bytes[i]
                        let lb = (b >= 65 && b <= 90) ? (b + 32) : b
                        if lb == first {
                            var matched = true
                            var k = 1
                            while k < nCount {
                                let cb = bytes[i + k]
                                let lcb = (cb >= 65 && cb <= 90) ? (cb + 32) : cb
                                if lcb != needleBytes[k] { matched = false; break }
                                k += 1
                            }
                            if matched {
                                offsets.append(i)
                                i += nCount
                                continue
                            }
                        }
                        i += 1
                    }
                }
                for off in offsets {
                    let start = sUTF8.index(sUTF8.startIndex, offsetBy: off)
                    let end = sUTF8.index(start, offsetBy: nCount)
                    ranges.append(start..<end)
                }
            }
            return ranges
        }
        var searchStart = source.startIndex
        while !Task.isCancelled, searchStart < source.endIndex,
            let range = source.range(
                of: needle, options: [.caseInsensitive, .diacriticInsensitive],
                range: searchStart..<source.endIndex)
        {
            ranges.append(range)
            searchStart = range.upperBound
        }
        if Pinyin.queryLooksLatin(needle) {
            ranges.append(contentsOf: Pinyin.matchingSourceRanges(query: needle, text: source))
        }
        return ranges
    }

    private static func paint(_ ranges: [Range<String.Index>], onto output: NSMutableAttributedString) {
        let source = output.string
        output.beginEditing()
        for range in ranges {
            output.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(range, in: source))
        }
        output.endEditing()
    }
}
