//
//  WhatsNewTests.swift
//  ArkéTests
//
//  The decisions behind the "What's new" sheet: when the current release
//  note is due, what a spoken-for launch does with it, what a fresh install
//  does, and that the feedback link carries what a report needs
//  (Docs/Features/Whats_New_Sheet.md §2).
//

import Foundation
import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("What's New Tests")
struct WhatsNewTests {

    private static func freshDefaults() throws -> UserDefaults {
        let suite = "WhatsNewTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private static let release = WhatsNewRelease(
        id: "test-1",
        period: "Test",
        items: [WhatsNewItem(title: "A", detail: "B")]
    )

    // MARK: Decision

    @Test("An install that never saw a note presents the current one (the upgrade from a build without the sheet)")
    func neverSeenPresents() {
        #expect(WhatsNewPresentation.decide(lastSeen: nil, current: "2026-12", hasPendingRoute: false, otherSheetShowing: false) == .present("2026-12"))
    }

    @Test("A note already seen is not shown again")
    func seenIsNothing() {
        #expect(WhatsNewPresentation.decide(lastSeen: "2026-12", current: "2026-12", hasPendingRoute: false, otherSheetShowing: false) == .nothing)
    }

    @Test("A newer note after an older seen one is shown")
    func newerPresents() {
        #expect(WhatsNewPresentation.decide(lastSeen: "2026-12", current: "2027-02", hasPendingRoute: false, otherSheetShowing: false) == .present("2027-02"))
    }

    @Test("No release note, nothing to show, whatever was seen before")
    func noCurrentIsNothing() {
        #expect(WhatsNewPresentation.decide(lastSeen: nil, current: nil, hasPendingRoute: false, otherSheetShowing: false) == .nothing)
        #expect(WhatsNewPresentation.decide(lastSeen: "2026-12", current: nil, hasPendingRoute: false, otherSheetShowing: false) == .nothing)
    }

    @Test("A launch from a notification tap keeps the note for the next launch; so does another sheet")
    func spokenForLaunchWaits() {
        #expect(WhatsNewPresentation.decide(lastSeen: nil, current: "2026-12", hasPendingRoute: true, otherSheetShowing: false) == .waitForNextLaunch)
        #expect(WhatsNewPresentation.decide(lastSeen: nil, current: "2026-12", hasPendingRoute: false, otherSheetShowing: true) == .waitForNextLaunch)
    }

    @Test("A spoken-for launch never outranks 'already seen'")
    func seenBeatsPendingRoute() {
        #expect(WhatsNewPresentation.decide(lastSeen: "2026-12", current: "2026-12", hasPendingRoute: true, otherSheetShowing: true) == .nothing)
    }

    // MARK: Store

    @Test("Acknowledging the current note clears it; a fresh store owes it")
    func acknowledgeClears() throws {
        let store = WhatsNewStore(defaults: try Self.freshDefaults())
        #expect(store.lastSeenReleaseID == nil)
        #expect(store.releaseDue(current: Self.release) == Self.release)
        store.acknowledge(Self.release)
        #expect(store.lastSeenReleaseID == "test-1")
        #expect(store.releaseDue(current: Self.release) == nil)
    }

    @Test("A fresh install acknowledges the current note silently, and nothing when there is none")
    func freshInstallAcknowledgesSilently() throws {
        let store = WhatsNewStore(defaults: try Self.freshDefaults())
        store.acknowledgeCurrentSilently(current: nil)
        #expect(store.lastSeenReleaseID == nil)
        store.acknowledgeCurrentSilently(current: Self.release)
        #expect(store.lastSeenReleaseID == "test-1")
        #expect(store.releaseDue(current: Self.release) == nil)
    }

    // MARK: Catalog

    @Test("Release ids are unique, non-empty and the current one is the last entry")
    func catalogIsWellFormed() {
        let ids = WhatsNewCatalog.releases.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
        #expect(WhatsNewCatalog.current?.id == ids.last)
        for release in WhatsNewCatalog.releases {
            #expect(!release.items.isEmpty, "release \(release.id) has no items")
            #expect(!release.period.isEmpty, "release \(release.id) has no period")
        }
    }

    // MARK: Feedback link

    @Test("The feedback link is a mailto to the interim address with a subject and a body naming the release, device and OS")
    func feedbackLinkCarriesContext() throws {
        let url = try #require(WhatsNewFeedback.mailURL(for: Self.release, osVersion: "Version 26.2", deviceModel: "iPhone17,1"))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "mailto")
        #expect(components.path == WhatsNewFeedback.address)
        let items = components.queryItems ?? []
        let subject = items.first { $0.name == "subject" }?.value
        let body = items.first { $0.name == "body" }?.value ?? ""
        #expect(subject?.isEmpty == false)
        #expect(body.contains("test-1"))
        #expect(body.contains("iPhone17,1"))
        #expect(body.contains("Version 26.2"))
    }

    @Test("The device model reads as a hardware identifier, not empty")
    func deviceModelIsNonEmpty() {
        #expect(!WhatsNewFeedback.deviceModel().isEmpty)
    }
}
