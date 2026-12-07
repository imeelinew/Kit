import AppKit
import Foundation

/// Lightweight single-pass multi-language highlighter for clipboard snippets.
enum CodeSyntaxHighlighter {
    static let maximumHighlightedBytes = 512 * 1024

    private static let keywords: Set<String> = [
        "import", "from", "export", "default", "as", "const", "let", "var", "function", "return",
        "if", "else", "for", "while", "do", "switch", "case", "break", "continue", "class",
        "struct", "enum", "protocol", "extension", "func", "guard", "defer", "throw", "throws",
        "try", "catch", "async", "await", "in", "is", "nil", "self", "super", "true", "false",
        "null", "undefined", "new", "typeof", "instanceof", "def", "lambda", "with", "yield",
        "pass", "raise", "public", "private", "protected", "internal", "static", "final",
        "override", "mutating", "where", "associatedtype", "some", "any", "interface", "type",
        "implements", "extends", "package", "use", "mod", "pub", "fn", "match", "impl", "trait",
        "dyn", "SELECT", "FROM", "WHERE", "JOIN", "INSERT", "UPDATE", "DELETE", "CREATE", "DROP",
        "ALTER", "VALUES", "INTO", "AND", "OR", "NOT", "AS", "NULL",
    ]

    private static let directives: Set<String> = [
        "include", "define", "if", "ifdef", "ifndef", "endif", "pragma",
    ]

    static func highlight(
        _ source: String,
        attributes: [NSAttributedString.Key: Any]
    ) -> NSMutableAttributedString {
        let output = NSMutableAttributedString(string: source, attributes: attributes)
        guard source.utf8.count <= maximumHighlightedBytes else { return output }

        var copy = source
        copy.withUTF8 { bytes in
            let count = bytes.count
            guard count > 0 else { return }
            output.beginEditing()
            defer { output.endEditing() }

            var i = 0
            var u16 = 0
            var lineStart = true

            @inline(__always)
            func advance(_ n: Int) {
                var k = 0
                while k < n && i < count {
                    let b = bytes[i]
                    if b < 0x80 { i += 1; u16 += 1; k += 1 }
                    else if b < 0xE0 { let step = min(2, count - i); i += step; u16 += 1; k += step }
                    else if b < 0xF0 { let step = min(3, count - i); i += step; u16 += 1; k += step }
                    else { let step = min(4, count - i); i += step; u16 += 2; k += step }
                }
            }

            @inline(__always)
            func skipToEOL() {
                while i < count && bytes[i] != 0x0A { advance(1) }
            }

            @inline(__always)
            func isIdentStart(_ b: UInt8) -> Bool {
                (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b == 36
            }

            @inline(__always)
            func isIdentCont(_ b: UInt8) -> Bool {
                isIdentStart(b) || (b >= 48 && b <= 57)
            }

            @inline(__always)
            func isDigit(_ b: UInt8) -> Bool { b >= 48 && b <= 57 }

            @inline(__always)
            func isHex(_ b: UInt8) -> Bool {
                isDigit(b) || (b >= 65 && b <= 70) || (b >= 97 && b <= 102)
            }

            while i < count {
                if (i & 0x3FF) == 0 && Task.isCancelled { return }
                let b = bytes[i]

                if b == 0x0A {
                    i += 1; u16 += 1; lineStart = true; continue
                }
                if b == 0x20 || b == 0x09 || b == 0x0D {
                    i += 1; u16 += 1; continue
                }

                // Line-start preprocessor directive or `#` comment
                if b == 0x23 && lineStart {
                    let startU16 = u16
                    let next = i + 1 < count ? bytes[i + 1] : 0
                    var isDirective = next == 0x21 // #!
                    if !isDirective && ((next >= 97 && next <= 122) || (next >= 65 && next <= 90)) {
                        var j = i + 1
                        while j < count && ((bytes[j] >= 97 && bytes[j] <= 122) || (bytes[j] >= 65 && bytes[j] <= 90)) {
                            j += 1
                        }
                        if j - (i + 1) <= 7 {
                            let word = String(decoding: bytes[(i + 1)..<j], as: UTF8.self)
                            isDirective = directives.contains(word)
                        }
                    }
                    skipToEOL()
                    output.addAttribute(
                        .foregroundColor,
                        value: isDirective ? NSColor.systemOrange : NSColor.secondaryLabelColor,
                        range: NSRange(location: startU16, length: u16 - startU16))
                    lineStart = false
                    continue
                }

                lineStart = false

                // Comments: /* ... */ and // ...
                if b == 0x2F && i + 1 < count {
                    let next = bytes[i + 1]
                    if next == 0x2F {
                        let startU16 = u16
                        skipToEOL()
                        output.addAttribute(
                            .foregroundColor, value: NSColor.secondaryLabelColor,
                            range: NSRange(location: startU16, length: u16 - startU16))
                        continue
                    } else if next == 0x2A {
                        let startU16 = u16
                        i += 2; u16 += 2
                        while i < count {
                            if bytes[i] == 0x2A && i + 1 < count && bytes[i + 1] == 0x2F {
                                i += 2; u16 += 2; break
                            }
                            advance(1)
                        }
                        output.addAttribute(
                            .foregroundColor, value: NSColor.secondaryLabelColor,
                            range: NSRange(location: startU16, length: u16 - startU16))
                        continue
                    }
                }

                // Strings: "...", '...', `...`
                if b == 0x22 || b == 0x27 || b == 0x60 {
                    let quote = b
                    let startI = i
                    let startU16 = u16
                    i += 1; u16 += 1
                    var closed = false
                    while i < count {
                        let c = bytes[i]
                        if c == 0x5C && i + 1 < count {
                            i += 1; u16 += 1
                            advance(1)
                            continue
                        }
                        if c == quote {
                            i += 1; u16 += 1
                            closed = true
                            break
                        }
                        advance(1)
                    }
                    if closed {
                        output.addAttribute(
                            .foregroundColor, value: NSColor.systemRed,
                            range: NSRange(location: startU16, length: u16 - startU16))
                    } else {
                        i = startI + 1; u16 = startU16 + 1
                    }
                    continue
                }

                // Numbers: 0x..., 0b..., \d+(.\d+)?
                if isDigit(b) {
                    let prevIsWord = i > 0 && isIdentCont(bytes[i - 1])
                    let startU16 = u16
                    i += 1; u16 += 1
                    if !prevIsWord {
                        if b == 0x30 && i < count && (bytes[i] == 0x78 || bytes[i] == 0x58) {
                            i += 1; u16 += 1
                            while i < count && isHex(bytes[i]) { i += 1; u16 += 1 }
                        } else if b == 0x30 && i < count && (bytes[i] == 0x62 || bytes[i] == 0x42) {
                            i += 1; u16 += 1
                            while i < count && (bytes[i] == 0x30 || bytes[i] == 0x31) { i += 1; u16 += 1 }
                        } else {
                            while i < count && isDigit(bytes[i]) { i += 1; u16 += 1 }
                            if i + 1 < count && bytes[i] == 0x2E && isDigit(bytes[i + 1]) {
                                i += 1; u16 += 1
                                while i < count && isDigit(bytes[i]) { i += 1; u16 += 1 }
                            }
                        }
                        if i == count || !isIdentCont(bytes[i]) {
                            output.addAttribute(
                                .foregroundColor, value: NSColor.systemBlue,
                                range: NSRange(location: startU16, length: u16 - startU16))
                        }
                    }
                    continue
                }

                // Identifiers: keywords, PascalCase types, function calls
                if isIdentStart(b) {
                    let startI = i
                    let startU16 = u16
                    i += 1; u16 += 1
                    while i < count && isIdentCont(bytes[i]) { i += 1; u16 += 1 }
                    let word = String(decoding: bytes[startI..<i], as: UTF8.self)
                    let range = NSRange(location: startU16, length: u16 - startU16)
                    if keywords.contains(word) {
                        output.addAttribute(.foregroundColor, value: NSColor.systemPurple, range: range)
                    } else if b >= 65 && b <= 90 {
                        output.addAttribute(.foregroundColor, value: NSColor.systemTeal, range: range)
                    } else {
                        var j = i
                        while j < count && (bytes[j] == 0x20 || bytes[j] == 0x09) { j += 1 }
                        if j < count && bytes[j] == 0x28 {
                            output.addAttribute(.foregroundColor, value: NSColor.systemIndigo, range: range)
                        }
                    }
                    continue
                }

                advance(1)
            }
        }
        return output
    }
}
