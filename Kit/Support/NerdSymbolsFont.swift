import AppKit
import CoreText

/// Bundled Symbols Nerd Font Mono glyph fallback for Powerline / Nerd Font PUA icons.
enum NerdSymbolsFont {
    private static let resourceName = "SymbolsNerdFontMono-Regular"
    private static let postScriptName = "SymbolsNFM"

    private static let registration: Bool = {
        let url =
            Bundle.main.url(forResource: resourceName, withExtension: "ttf", subdirectory: "Fonts")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "ttf")
        guard let url else { return false }
        var error: Unmanaged<CFError>?
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
    }()

    static func register() { _ = registration }

    static func nsFont(ofSize size: CGFloat) -> NSFont? {
        register()
        return NSFont(name: postScriptName, size: size)
    }

    /// Only Nerd Font private-use icons need an explicit cascade. Ordinary text stays on
    /// the system fallback path without allocating NSString bridges or glyph buffers.
    static func privateUseRanges(in plain: String) -> [NSRange] {
        if plain.utf8.allSatisfy({ $0 < 0x80 }) { return [] }
        var ranges: [NSRange] = []
        var offset = 0
        var bridged: NSString?
        for scalar in plain.unicodeScalars {
            let v = scalar.value
            if (v >= 0xE000 && v <= 0xF8FF)
                || (v >= 0xF0000 && v <= 0xFFFFD)
                || (v >= 0x100000 && v <= 0x10FFFD)
            {
                let ns = bridged ?? {
                    let s = plain as NSString
                    bridged = s
                    return s
                }()
                let range = ns.rangeOfComposedCharacterSequence(at: offset)
                if ranges.last != range { ranges.append(range) }
            }
            offset += v > 0xFFFF ? 2 : 1
        }
        return ranges
    }

    /// Assigns the symbols font to private-use characters the run / base font cannot render.
    static func applyFallback(to mutable: NSMutableAttributedString, baseFont: NSFont) {
        let ranges = privateUseRanges(in: mutable.string)
        guard !ranges.isEmpty, let symbols = nsFont(ofSize: baseFont.pointSize) else { return }
        let string = mutable.string as NSString
        let symbolsCT = symbols as CTFont
        var characters: [UniChar] = []
        var glyphs: [CGGlyph] = []

        mutable.beginEditing()
        defer { mutable.endEditing() }
        for range in ranges {
            let len = range.length
            if characters.count < len {
                characters = [UniChar](repeating: 0, count: len)
                glyphs = [CGGlyph](repeating: 0, count: len)
            }
            string.getCharacters(&characters, range: range)
            let runFont =
                (mutable.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
                ?? baseFont
            if !CTFontGetGlyphsForCharacters(runFont as CTFont, &characters, &glyphs, len),
                CTFontGetGlyphsForCharacters(symbolsCT, &characters, &glyphs, len)
            {
                mutable.addAttribute(.font, value: symbols, range: range)
            }
        }
    }
}
