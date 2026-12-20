//
//  NameComparisonKey.swift
//  Arké
//
//  One comparison key for user-visible names (contacts, tags), so a second
//  "Alice" cannot slip past the duplicate check by spelling: Cyrillic or
//  Greek letters that draw like Latin ones, zero-width or other invisible
//  characters, compatibility forms, stray punctuation, doubled spaces.
//  Used by the editors' name validation, the metadata import's name match
//  and the proximity sheet's remote-label contact (Tier 1 "Look-alike
//  contact names", filed 2026-12-09).
//

import Foundation

enum NameComparisonKey {

    /// The key two names are compared by. Not for display and not stable
    /// across app versions; compute it on both sides at comparison time.
    nonisolated static func make(_ name: String) -> String {
        // 1. Drop invisible characters (format controls such as zero-width
        //    space and joiners, soft hyphen, bidi marks, BOM) and the
        //    variation selectors, which carry no shape of their own
        var cleaned = String(name.unicodeScalars.filter { !isInvisible($0) })

        // 2. Compatibility decomposition + composition (NFKC): full-width
        //    letters, ligatures, circled or mathematical letters become
        //    their plain forms
        cleaned = cleaned.precomposedStringWithCompatibilityMapping

        // 3. Case, diacritics and width folded
        cleaned = cleaned.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)

        // 4. Look-alike letters from other scripts mapped onto Latin
        cleaned = String(cleaned.map { lookAlikes[$0] ?? $0 })

        // 5. Punctuation at either end dropped ("Alice." is "Alice"), inner
        //    whitespace runs collapsed, ends trimmed. Symbols stay: emoji
        //    are symbols, and trimming them made every emoji-only name the
        //    same empty key (review 2026-12-20 F2). A name that is nothing
        //    but punctuation keeps itself as the key for the same reason.
        let trimmed = cleaned.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        let kept = trimmed.isEmpty ? cleaned.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        let words = kept.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return words.joined(separator: " ")
    }

    /// Whether two names would collide under the key.
    nonisolated static func matches(_ a: String, _ b: String) -> Bool {
        make(a) == make(b)
    }

    /// A display name for a contact the app names itself (a remote label
    /// from the proximity exchange) that cannot collide with an existing
    /// one: invisible characters are removed from the label, and a
    /// look-alike collision gets a numeric suffix, "Alice (2)". An empty
    /// label after cleaning falls back to `fallback`.
    nonisolated static func uniqueDisplayName(
        from label: String?,
        existing existingNames: [String],
        fallback: String
    ) -> String {
        let cleaned = (label ?? "")
            .unicodeScalars.filter { !isInvisible($0) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? fallback : cleaned
        let taken = Set(existingNames.map(make))
        guard taken.contains(make(base)) else { return base }
        var suffix = 2
        while taken.contains(make("\(base) (\(suffix))")) {
            suffix += 1
        }
        return "\(base) (\(suffix))"
    }

    // MARK: - Tables

    /// Format characters (general category Cf), variation selectors and the
    /// combining grapheme joiner: everything that is drawn as nothing.
    private nonisolated static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .format:
            return true
        default:
            break
        }
        switch scalar.value {
        case 0xFE00...0xFE0F, 0xE0100...0xE01EF, // variation selectors
             0x034F,                              // combining grapheme joiner
             0x180B...0x180D,                     // Mongolian free variation selectors
             0x3164, 0xFFA0:                      // Hangul fillers
            return true
        default:
            return false
        }
    }

    /// Lower-case look-alikes after the case fold: Cyrillic and Greek
    /// letters whose glyphs are indistinguishable from a Latin letter in
    /// most UI fonts. Not a full confusables table; the common homoglyphs
    /// a person would type or paste to make a second "Alice".
    private nonisolated static let lookAlikes: [Character: Character] = [
        // Cyrillic
        "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x",
        "і": "i", "ј": "j", "ѕ": "s", "һ": "h", "ԁ": "d", "ԛ": "q", "ԝ": "w",
        "ѵ": "v", "т": "t", "к": "k", "м": "m",
        "н": "h", "в": "b", "ѡ": "w", "ӏ": "l", "ё": "e", "ї": "i",
        // Greek
        "α": "a", "ο": "o", "ρ": "p", "ν": "v", "υ": "u", "ι": "i", "κ": "k",
        "χ": "x", "τ": "t", "ε": "e", "η": "n", "μ": "u", "β": "b", "ϲ": "c",
        "ϳ": "j", "ꞵ": "b",
        // Others
        "ɑ": "a", "ı": "i", "ȷ": "j", "ɡ": "g", "ꭺ": "a"
    ]
}
