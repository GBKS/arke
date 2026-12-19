//
//  DebugLogExporterTests.swift
//  ArkéTests
//
//  bark's per-coin refresh verdicts reach the unified log at error level and
//  were nine in ten of an export's error entries on a wallet with dust
//  (2026-11-20, 2026-12-19). The export files them under DEBUG; everything
//  else keeps its level.
//

import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Debug log export: bark selection noise")
struct DebugLogExporterTests {

    private let target = "bark::vtxo::selection"

    @Test("bark's refresh verdicts are filed under DEBUG", arguments: [
        "VTXO 717c…:0 must be refreshed: expiry 980302 at tip 980726, exit depth 26 with limit Some(100)",
        "VTXO 717c…:0 is about to expire, should be refreshed on next opportunity",
        "VTXO 717c…:0 exit depth 60 is approaching the server maximum of 100; should be refreshed on next opportunity",
        "VTXO 717c…:0 is uneconomical to exit, should be refreshed",
    ])
    func verdictsDemoted(message: String) {
        #expect(DebugLogExporter.exportLevel(category: target, message: message, level: "ERROR") == "DEBUG")
    }

    @Test("Other errors from the same target keep their level")
    func otherSelectionErrorsKept() {
        #expect(DebugLogExporter.exportLevel(category: target, message: "failed to read VTXO state", level: "ERROR") == "ERROR")
    }

    @Test("The same words from an app category are not touched")
    func appCategoriesUntouched() {
        #expect(DebugLogExporter.exportLevel(category: "VTXORefresh", message: "3 coins must be refreshed", level: "ERROR") == "ERROR")
    }
}
