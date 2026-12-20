//
//  NameComparisonKeyTests.swift
//  Arke
//
//  Pins the look-alike name key (Tier 1 "Look-alike contact names", filed
//  2026-12-09): the duplicate checks in the contact and tag editors, the
//  metadata import's name match and the proximity sheet's remote-label
//  contact all compare names through it.
//

import Foundation
import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Name Comparison Key Tests")
struct NameComparisonKeyTests {

    @Test("Case, surrounding whitespace and doubled spaces do not make a new name")
    func caseAndWhitespace() {
        #expect(NameComparisonKey.matches("Alice", " alice "))
        #expect(NameComparisonKey.matches("Alice  Smith", "alice smith"))
        #expect(NameComparisonKey.make("  Groceries ") == "groceries")
    }

    @Test("Invisible characters are ignored")
    func invisibleCharacters() {
        #expect(NameComparisonKey.matches("Alice", "Ali\u{200B}ce"))      // zero-width space
        #expect(NameComparisonKey.matches("Alice", "Alice\u{200D}"))      // zero-width joiner
        #expect(NameComparisonKey.matches("Alice", "\u{FEFF}Alice"))      // BOM
        #expect(NameComparisonKey.matches("Alice", "Al\u{00AD}ice"))      // soft hyphen
        #expect(NameComparisonKey.matches("Alice", "\u{202E}Alice"))      // bidi override
    }

    @Test("Cyrillic and Greek look-alikes fold onto Latin")
    func homoglyphs() {
        #expect(NameComparisonKey.matches("Alice", "Аlice"))              // Cyrillic А
        #expect(NameComparisonKey.matches("Alice", "Alісе"))              // Cyrillic і, с, е
        #expect(NameComparisonKey.matches("Bob", "Βοb"))                  // Greek Β, ο
        #expect(NameComparisonKey.matches("Paypal", "Раураl"))            // Cyrillic Р, а, у, р, а
    }

    @Test("Compatibility forms, width and diacritics fold")
    func compatibilityForms() {
        #expect(NameComparisonKey.matches("Alice", "Ａｌｉｃｅ"))            // full-width
        #expect(NameComparisonKey.matches("Alice", "Alicé"))
        #expect(NameComparisonKey.matches("Office", "O\u{FB03}ce"))       // ffi ligature
        #expect(NameComparisonKey.matches("Alice", "Ⓐlice"))              // circled A
    }

    @Test("Punctuation at the ends is dropped, inside it stays")
    func punctuation() {
        #expect(NameComparisonKey.matches("Alice", "Alice."))
        #expect(NameComparisonKey.matches("Alice", "“Alice”"))
        #expect(!NameComparisonKey.matches("Alice Smith", "Alice-Smith"))
    }

    @Test("Genuinely different names stay different")
    func differentNames() {
        #expect(!NameComparisonKey.matches("Alice", "Alicia"))
        #expect(!NameComparisonKey.matches("Alice", "Alice 2"))
        #expect(!NameComparisonKey.matches("Groceries", "Rent"))
        #expect(!NameComparisonKey.matches("Мама", "Папа"))
        #expect(!NameComparisonKey.matches("Любовь", "Любовв"))
    }

    @Test("Emoji-only and punctuation-only names keep their identity")
    func symbolOnlyNames() {
        // Review 2026-12-20 F2: trimming symbols made all of these the empty key
        #expect(!NameComparisonKey.matches("🍕", "🏠"))
        #expect(!NameComparisonKey.matches("***", "!!!"))
        #expect(!NameComparisonKey.matches("€ Rent", "Rent"))
        #expect(!NameComparisonKey.matches("Mom ❤️", "Mom"))
        #expect(NameComparisonKey.matches("🍕", " 🍕 "))
        #expect(!NameComparisonKey.make("🍕").isEmpty)
        #expect(!NameComparisonKey.make("...").isEmpty)
    }

    @Test("A remote label gets a unique display name")
    func uniqueDisplayName() {
        let existing = ["Alice", "Bob"]
        #expect(NameComparisonKey.uniqueDisplayName(from: "Carol", existing: existing, fallback: "Unknown") == "Carol")
        #expect(NameComparisonKey.uniqueDisplayName(from: "alice", existing: existing, fallback: "Unknown") == "alice (2)")
        #expect(NameComparisonKey.uniqueDisplayName(from: "Аlice", existing: existing, fallback: "Unknown") == "Аlice (2)")
        #expect(NameComparisonKey.uniqueDisplayName(from: "Alice", existing: ["Alice", "Alice (2)"], fallback: "Unknown") == "Alice (3)")
        // Invisible characters are removed from what is stored, not just compared
        #expect(NameComparisonKey.uniqueDisplayName(from: "Ca\u{200B}rol", existing: existing, fallback: "Unknown") == "Carol")
        #expect(NameComparisonKey.uniqueDisplayName(from: nil, existing: existing, fallback: "Unknown") == "Unknown")
        #expect(NameComparisonKey.uniqueDisplayName(from: "\u{200B}", existing: existing, fallback: "Unknown") == "Unknown")
    }
}
