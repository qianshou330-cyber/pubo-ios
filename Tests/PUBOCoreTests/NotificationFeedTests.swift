import Foundation
import XCTest
@testable import PUBOCore

final class NotificationFeedTests: XCTestCase {
    func testChangingBackBeforeTheNextCategoryLoadsRequiresARequest() {
        var state = NotificationRefreshState()
        state.didLoad("all", revision: state.revision)
        state.clearDisplayedQuery()
        XCTAssertNil(state.loadedQuery)
        XCTAssertNotEqual(state.loadedQuery, "all", "The emptied list cannot be reused as an all-tab result")
    }

    func testReconnectDuringFetchStaysPendingUntilTopIsRefetched() {
        var state = NotificationRefreshState()
        let initialRevision = state.revision
        state.invalidate()
        state.didLoad("all", revision: initialRevision)
        XCTAssertFalse(state.shouldRefresh("all", atTop: false))
        XCTAssertFalse(state.shouldRefresh("mentions", atTop: true))
        XCTAssertTrue(state.shouldRefresh("all", atTop: true))
        state.didLoad("all", revision: state.revision)
        XCTAssertFalse(state.shouldRefresh("all", atTop: true))
    }

    func testTabsUseTheirOwnEndpointsAndParameters() {
        XCTAssertEqual(NotificationTab.all.endpoint, "i/notifications-grouped")
        XCTAssertEqual(NotificationTab.all.parameters(filter: .reaction, until: "older"), [
            "limit": .number(20), "includeTypes": .strings(["reaction"]), "untilId": .string("older")
        ])
        XCTAssertEqual(NotificationTab.mentions.endpoint, "notes/mentions")
        XCTAssertEqual(NotificationTab.directNotes.endpoint, "notes/mentions")
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: .follow, until: nil), ["limit": .number(10)])
        XCTAssertEqual(NotificationTab.directNotes.parameters(filter: .follow, until: nil), ["limit": .number(10), "visibility": .string("specified")])
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 123)
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: nil, oldestFirst: true)["sinceId"], .string("0"))
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: nil, oldestFirst: true, date: date, calendar: utc)["sinceDate"], .number(0))
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: nil, date: date, calendar: utc)["untilDate"], .number(86_399_999))
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: "cursor", oldestFirst: true, date: date, calendar: utc), ["limit": .number(10), "sinceId": .string("cursor")])
    }

    func testDateFilterCoversFullLocalDayIncludingDSTBoundaries() throws {
        func calendar(identifier: String) throws -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
            return calendar
        }

        let shanghai = try calendar(identifier: "Asia/Shanghai")
        let shanghaiMidnight = try XCTUnwrap(shanghai.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 0, minute: 0, second: 0)))
        let shanghaiMidday = try XCTUnwrap(shanghai.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 14, minute: 35, second: 12)))
        let shanghaiNextMidnight = try XCTUnwrap(shanghai.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 0, minute: 0, second: 0)))
        let expectedShanghaiSince = floor(shanghaiMidnight.timeIntervalSince1970 * 1000)
        let expectedShanghaiUntil = floor(shanghaiNextMidnight.timeIntervalSince1970 * 1000) - 1
        XCTAssertEqual(expectedShanghaiUntil - expectedShanghaiSince, 86_399_999)

        for tab in [NotificationTab.mentions, NotificationTab.directNotes] {
            let fromMidnightForward = tab.parameters(filter: nil, until: nil, oldestFirst: true, date: shanghaiMidnight, calendar: shanghai)
            let fromMiddayForward = tab.parameters(filter: nil, until: nil, oldestFirst: true, date: shanghaiMidday, calendar: shanghai)
            let fromMidnightReverse = tab.parameters(filter: nil, until: nil, oldestFirst: false, date: shanghaiMidnight, calendar: shanghai)
            let fromMiddayReverse = tab.parameters(filter: nil, until: nil, oldestFirst: false, date: shanghaiMidday, calendar: shanghai)

            XCTAssertEqual(fromMidnightForward, fromMiddayForward)
            XCTAssertEqual(fromMidnightReverse, fromMiddayReverse)
            XCTAssertEqual(fromMiddayForward["sinceDate"], .number(expectedShanghaiSince))
            XCTAssertNil(fromMiddayForward["untilDate"])
            XCTAssertEqual(fromMiddayReverse["untilDate"], .number(expectedShanghaiUntil))
            XCTAssertNil(fromMiddayReverse["sinceDate"])
            if tab == .directNotes {
                XCTAssertEqual(fromMiddayForward["visibility"], .string("specified"))
                XCTAssertEqual(fromMiddayReverse["visibility"], .string("specified"))
            } else {
                XCTAssertNil(fromMiddayForward["visibility"])
                XCTAssertNil(fromMiddayReverse["visibility"])
            }

            let lateSameDayMs = floor(shanghaiNextMidnight.addingTimeInterval(-1).timeIntervalSince1970 * 1000)
            let nextDayStartMs = floor(shanghaiNextMidnight.timeIntervalSince1970 * 1000)
            XCTAssertLessThan(lateSameDayMs, expectedShanghaiUntil)
            XCTAssertGreaterThan(nextDayStartMs, expectedShanghaiUntil)

            let withCursorReverse = tab.parameters(filter: nil, until: "cursor-1", oldestFirst: false, date: shanghaiMidday, calendar: shanghai)
            XCTAssertEqual(withCursorReverse["untilId"], .string("cursor-1"))
            XCTAssertNil(withCursorReverse["untilDate"])
            let withCursorForward = tab.parameters(filter: nil, until: "cursor-2", oldestFirst: true, date: shanghaiMidday, calendar: shanghai)
            XCTAssertEqual(withCursorForward["sinceId"], .string("cursor-2"))
            XCTAssertNil(withCursorForward["sinceDate"])
        }

        XCTAssertEqual(
            NotificationTab.all.parameters(filter: nil, until: nil, oldestFirst: true, date: shanghaiMidday, calendar: shanghai),
            ["limit": .number(20)]
        )
        XCTAssertEqual(
            NotificationTab.all.parameters(filter: .mention, until: nil, oldestFirst: false, date: shanghaiMidday, calendar: shanghai),
            ["limit": .number(20), "includeTypes": .strings(["mention"])]
        )

        let la = try calendar(identifier: "America/Los_Angeles")
        let springStart = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 0, minute: 0, second: 0)))
        let springMidday = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12, minute: 0, second: 0)))
        let springNext = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 0, second: 0)))
        let springSince = floor(springStart.timeIntervalSince1970 * 1000)
        let springUntil = floor(springNext.timeIntervalSince1970 * 1000) - 1
        XCTAssertEqual(springUntil - springSince, 23 * 3_600_000 - 1)
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: nil, oldestFirst: true, date: springMidday, calendar: la)["sinceDate"], .number(springSince))
        XCTAssertEqual(NotificationTab.mentions.parameters(filter: nil, until: nil, oldestFirst: false, date: springMidday, calendar: la)["untilDate"], .number(springUntil))

        let fallStart = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 0, second: 0)))
        let fallMidday = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12, minute: 0, second: 0)))
        let fallNext = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 0, minute: 0, second: 0)))
        let fallSince = floor(fallStart.timeIntervalSince1970 * 1000)
        let fallUntil = floor(fallNext.timeIntervalSince1970 * 1000) - 1
        XCTAssertEqual(fallUntil - fallSince, 25 * 3_600_000 - 1)
        XCTAssertEqual(NotificationTab.directNotes.parameters(filter: nil, until: nil, oldestFirst: true, date: fallMidday, calendar: la)["sinceDate"], .number(fallSince))
        XCTAssertEqual(NotificationTab.directNotes.parameters(filter: nil, until: nil, oldestFirst: false, date: fallMidday, calendar: la)["untilDate"], .number(fallUntil))
        XCTAssertEqual(NotificationTab.directNotes.parameters(filter: nil, until: nil, oldestFirst: false, date: fallMidday, calendar: la)["visibility"], .string("specified"))
    }

    func testGroupedCursorCanAdvanceEvenAfterOneVisibleGroup() {
        let page = [Record(.object(["id": .string("oldest-id"), "type": .string("reaction:grouped")]))]
        XCTAssertEqual(NotificationKind(record: page[0]), .reaction)
        XCTAssertEqual(NotificationKind.allCases.count, 20)
        XCTAssertTrue(NotificationTab.all.canLoadOlder(page, previousCursor: "newer"))
        XCTAssertFalse(NotificationTab.all.canLoadOlder(page, previousCursor: "oldest-id"))
        XCTAssertFalse(NotificationTab.all.canLoadOlder([], previousCursor: "newer"))
        XCTAssertFalse(NotificationTab.mentions.canLoadOlder(page, previousCursor: nil))
    }

    func testBadgeSourceCountFallbackAndExplicitRead() {
        var badges = NotificationBadges()
        for (value, label) in [(12, "12"), (99, "99"), (126, "99+")] {
            badges.applyAccount(.object(["hasUnreadNotification": .bool(true), "unreadNotificationsCount": .number(Double(value))]))
            XCTAssertEqual(badges.notificationLabel, label)
        }
        badges.applyAccount(.null)
        XCTAssertEqual(badges.notificationLabel, "99+")
        badges.applyAccount(.object(["hasUnreadNotification": .bool(true)]))
        XCTAssertEqual(badges.notificationLabel, "•")
        badges.applyAccount(.object(["hasUnreadNotification": .bool(false), "unreadNotificationsCount": .number(7)]))
        XCTAssertNil(badges.notificationLabel)
        badges.applyAccount(.object(["hasUnreadNotification": .bool(true), "unreadNotificationsCount": .number(2.5)]))
        XCTAssertEqual(badges.notificationLabel, "•")
        badges.markNotificationsRead()
        XCTAssertNil(badges.notificationLabel)
    }

    func testGroupedTargetAndUnavailableNoteNeverOpenUnrelatedProfile() {
        let user: JSONValue = .object(["id": .string("actor")])
        let note: JSONValue = .object(["id": .string("source")])
        for type in ["reaction:grouped", "renote:grouped", "mention", "quote", "reply", "note", "reaction", "pollEnded"] {
            XCTAssertEqual(NotificationTarget.resolve(Record(.object(["type": .string(type), "user": user, "note": note]))), .note("source"))
            XCTAssertEqual(NotificationTarget.resolve(Record(.object(["type": .string(type), "user": user]))), .none)
        }
        for type in ["app", "test", "unknown"] {
            XCTAssertEqual(NotificationTarget.resolve(Record(.object(["type": .string(type), "user": user, "note": note]))), .none)
        }
    }
}
