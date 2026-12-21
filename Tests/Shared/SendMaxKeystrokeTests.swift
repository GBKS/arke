//
//  SendMaxKeystrokeTests.swift
//  ArkéTests
//
//  The bitcoin-field zero ruling (DECIDED 2026-12-21): a typed zero leaves
//  the amount empty like the fiat field, and Max clears only when the
//  resulting amount is non-zero and differs from the offered max.
//

import Testing
import Foundation

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Send Max keystroke rule")
struct SendMaxKeystrokeTests {

    @Test("A zero or empty entry is stored as nothing")
    func zeroIsEmpty() {
        #expect(SendViewModel.positive(0) == nil)
        #expect(SendViewModel.positive(nil) == nil)
        #expect(SendViewModel.positive(7) == 7)
    }

    @Test("Max survives a leading zero, a clear and re-typing the max")
    func maxSurvivesHarmlessWrites() {
        #expect(SendViewModel.maxSurvives(writing: 0, offeredMax: 5_000))
        #expect(SendViewModel.maxSurvives(writing: nil, offeredMax: 5_000))
        #expect(SendViewModel.maxSurvives(writing: 5_000, offeredMax: 5_000))
    }

    @Test("Max clears on a non-zero amount that is not the max")
    func maxClearsOnADifferentAmount() {
        #expect(!SendViewModel.maxSurvives(writing: 4_999, offeredMax: 5_000))
        #expect(!SendViewModel.maxSurvives(writing: 5, offeredMax: 5_000))
        // The form applied its own fallback and the view model never saw a
        // number: only an empty write keeps the flag
        #expect(!SendViewModel.maxSurvives(writing: 5, offeredMax: nil))
        #expect(SendViewModel.maxSurvives(writing: nil, offeredMax: nil))
    }
}
