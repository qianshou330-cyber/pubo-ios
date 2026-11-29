import XCTest
@testable import PUBOCore

final class TimelineStateTests: XCTestCase {
    private func note(_ id: String, _ fields: [String: JSONValue] = [:]) -> Record {
        var data = fields; data["id"] = .string(id); return Record(.object(data))
    }
    func testFirstUseAndExistingChoice() {
        var p = TimelinePreferences(); XCTAssertEqual(p.selected, "local")
        p.selected = "home"; p.normalize(available: ["home", "local"]); XCTAssertEqual(p.selected, "home")
        p.selected = "local"; p.normalize(available: ["home"]); XCTAssertEqual(p.selected, "home")
    }
    func testFiltersAreMutuallyExclusiveAndUseServerParameterNames() {
        var p = TimelinePreferences(); p.setReplies(true); p.setOnlyFiles(true)
        XCTAssertFalse(p.withReplies); XCTAssertEqual(p.parameters["withFiles"], .bool(true))
        p.setReplies(true); XCTAssertFalse(p.onlyFiles)
        p.selected = "global"; XCTAssertNil(p.parameters["withReplies"])
        XCTAssertNil(p.parameters["withSensitive"])
    }
    func testPendingDeduplicationAndStableRawPaginationCursor() {
        var state = TimelineState(); let p = TimelinePreferences()
        state.page([note("004"), note("003")], older: false, preferences: p, accountID: "me")
        state.receive(note("005"), atTop: false, preferences: p, accountID: "me")
        state.receive(note("005"), atTop: false, preferences: p, accountID: "me")
        XCTAssertEqual(state.notes.map(\.id), ["004", "003"]); XCTAssertEqual(state.pending.count, 1)
        state.revealPending(); XCTAssertEqual(state.notes.map(\.id), ["005", "004", "003"])
        XCTAssertEqual(state.olderCursor, "003")
        state.page([note("003"), note("002")], older: true, preferences: p, accountID: "me")
        XCTAssertEqual(state.notes.count, 4); XCTAssertEqual(state.olderCursor, "002")
    }
    func testDeletionAlsoUpdatesQuotesAndNeverResurrects() {
        var state = TimelineState(); let p = TimelinePreferences()
        let target = note("001", ["text": .string("旧正文")])
        let quote = note("002", ["text": .string("引用"), "renote": target.raw])
        state.page([quote, target], older: false, preferences: p, accountID: "me")
        state.apply(.init(id: "001", kind: "deleted", body: .null), accountID: "me")
        XCTAssertEqual(state.notes.count, 1); XCTAssertTrue(state.notes[0]["renote"]["deleted"].bool)
        XCTAssertNil(state.notes[0]["renote"]["text"].string)
        state.page([target], older: true, preferences: p, accountID: "me"); XCTAssertEqual(state.notes.count, 1)
        state.page([quote], older: false, preferences: p, accountID: "me")
        XCTAssertNil(state.notes[0]["renote"]["text"].string, "A delayed page must not revive deleted quoted content")
        state.apply(.init(id: "001", kind: "replaced", body: target.raw), accountID: "me")
        XCTAssertTrue(state.notes[0]["renote"]["deleted"].bool)
    }
    func testReactionUpdateAndNestedSubscriptions() {
        let source = note("001", ["reactions": .object(["❤️": .number(1)])])
        let quote = note("002", ["text": .string("引用"), "renote": source.raw])
        let update = NoteStreamEvent(id: "001", kind: "reacted", body: .object(["userId": .string("me"), "reaction": .string("❤️")]))
        let result = update.applying(to: quote, accountID: "me")
        XCTAssertEqual(result["renote"]["reactions"]["❤️"].int, 2)
        XCTAssertEqual(result["renote"]["myReaction"].string, "❤️")
        XCTAssertEqual(result["renote"]["reactionCount"].int, 2)
        let duplicate = update.applying(to: result, accountID: "me")
        XCTAssertEqual(duplicate["renote"]["reactions"]["❤️"].int, 2, "An event after the user's API readback must not increment twice")
        XCTAssertEqual(TimelinePresentation.capturedIDs([quote]), ["001", "002"])
    }
    func testLateOwnRemovalPreservesNewReactionAfterReadback() {
        let verified = note("001", ["myReaction": .string("B"), "reactions": .object(["A": .number(4), "B": .number(3)]), "reactionCount": .number(7)])
        let oldRemoval = NoteStreamEvent(id: "001", kind: "unreacted", body: .object(["userId": .string("me"), "reaction": .string("A")]))
        let delayed = oldRemoval.applying(to: verified, accountID: "me")
        XCTAssertEqual(delayed["myReaction"].string, "B")
        XCTAssertEqual(delayed["reactions"]["A"].int, 4)
        XCTAssertEqual(delayed["reactionCount"].int, 7)
        let newReaction = NoteStreamEvent(id: "001", kind: "reacted", body: .object(["userId": .string("me"), "reaction": .string("B")]))
        XCTAssertEqual(newReaction.applying(to: delayed, accountID: "me")["reactions"]["B"].int, 3)
        let ownRemoval = NoteStreamEvent(id: "001", kind: "unreacted", body: .object(["userId": .string("me"), "reaction": .string("B")]))
        let removed = ownRemoval.applying(to: verified, accountID: "me")
        XCTAssertNil(removed["myReaction"].string)
        XCTAssertEqual(removed["reactions"]["B"].int, 2)
        let otherRemoval = NoteStreamEvent(id: "001", kind: "unreacted", body: .object(["userId": .string("other"), "reaction": .string("A")]))
        let other = otherRemoval.applying(to: verified, accountID: "me")
        XCTAssertEqual(other["myReaction"].string, "B")
        XCTAssertEqual(other["reactions"]["A"].int, 3)
    }
    func testOlderPageIsNotDroppedAtFormerMemoryWindowBoundary() {
        var state = TimelineState(); let p = TimelinePreferences()
        let rows = (1...2000).reversed().map { note(String(format: "%06d", $0)) }
        state.page(rows, older: false, preferences: p, accountID: "me")
        state.page([note("000000")], older: true, preferences: p, accountID: "me")
        XCTAssertEqual(state.notes.last?.id, "000000"); XCTAssertEqual(state.notes.first?.id, "002000")
    }
    func testReplacingCachePageDropsStaleRowsResetsCursorAndPreservesDeletedSet() {
        var state = TimelineState(); let p = TimelinePreferences()
        state.page([note("010"), note("005"), note("001")], older: false, preferences: p, accountID: "me")
        XCTAssertEqual(state.olderCursor, "001")

        state.apply(.init(id: "009", kind: "deleted", body: .null), accountID: "me")
        state.receive(note("012"), atTop: false, preferences: p, accountID: "me")
        state.receive(note("011"), atTop: false, preferences: p, accountID: "me")

        let deletedTarget = note("009", ["text": .string("已删除原文")])
        let quoteOfDeleted = note("008", ["text": .string("引用已删"), "renote": deletedTarget.raw])
        state.page([note("011"), deletedTarget, quoteOfDeleted], older: false, preferences: p, accountID: "me", replacing: true)

        XCTAssertEqual(state.notes.map(\.id), ["011", "008"])
        XCTAssertEqual(state.olderCursor, "008")
        XCTAssertTrue(state.notes[1]["renote"]["deleted"].bool)
        XCTAssertNil(state.notes[1]["renote"]["text"].string)
        XCTAssertEqual(state.pending.map(\.id), ["012"])

        // Normal merge (replacing: false default) must preserve existing rows and cursor.
        state.page([note("013")], older: false, preferences: p, accountID: "me")
        XCTAssertEqual(state.notes.map(\.id), ["013", "011", "008"])
        XCTAssertEqual(state.olderCursor, "008")

        // Replacing with an empty server page clears stale rows and cursor.
        state.page([], older: false, preferences: p, accountID: "me", replacing: true)
        XCTAssertTrue(state.notes.isEmpty)
        XCTAssertNil(state.olderCursor)
    }
    func testNoteStreamEventNormalizesLocalCustomEmojiReactions() {
        let initial = note("001", [
            "myReaction": .string(":a2o_lite_aijing1:"),
            "reactions": .object([":a2o_lite_aijing1:": .number(1)]),
            "reactionCount": .number(1),
        ])

        let duplicateOwn = NoteStreamEvent(
            id: "001",
            kind: "reacted",
            body: .object(["userId": .string("me"), "reaction": .string(":a2o_lite_aijing1@.:")])
        )
        let afterDuplicate = duplicateOwn.applying(to: initial, accountID: "me")
        XCTAssertEqual(afterDuplicate["reactions"].object.count, 1)
        XCTAssertEqual(afterDuplicate["reactions"][":a2o_lite_aijing1:"].int, 1)
        XCTAssertEqual(afterDuplicate["reactionCount"].int, 1)

        let otherUserReacted = NoteStreamEvent(
            id: "001",
            kind: "reacted",
            body: .object(["userId": .string("other"), "reaction": .string(":a2o_lite_aijing1@.:")])
        )
        let afterOther = otherUserReacted.applying(to: afterDuplicate, accountID: "me")
        XCTAssertEqual(afterOther["reactions"].object.count, 1)
        XCTAssertEqual(afterOther["reactions"][":a2o_lite_aijing1:"].int, 2)
        XCTAssertEqual(afterOther["reactionCount"].int, 2)

        let ownUnreacted = NoteStreamEvent(
            id: "001",
            kind: "unreacted",
            body: .object(["userId": .string("me"), "reaction": .string(":a2o_lite_aijing1@.:")])
        )
        let afterUnreact = ownUnreacted.applying(to: afterOther, accountID: "me")
        XCTAssertNil(afterUnreact["myReaction"].string)
        XCTAssertEqual(afterUnreact["reactions"][":a2o_lite_aijing1:"].int, 1)
        XCTAssertEqual(afterUnreact["reactionCount"].int, 1)

        let remoteReacted = NoteStreamEvent(
            id: "001",
            kind: "reacted",
            body: .object(["userId": .string("remoteUser"), "reaction": .string(":a2o_lite_aijing1@other.host:")])
        )
        let afterRemote = remoteReacted.applying(to: afterUnreact, accountID: "me")
        XCTAssertEqual(afterRemote["reactions"].object.count, 2)
        XCTAssertEqual(afterRemote["reactions"][":a2o_lite_aijing1:"].int, 1)
        XCTAssertEqual(afterRemote["reactions"][":a2o_lite_aijing1@other.host:"].int, 1)
        XCTAssertEqual(afterRemote["reactionCount"].int, 2)
    }
}
