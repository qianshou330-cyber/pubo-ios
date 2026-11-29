import XCTest
@testable import PUBOCore

final class NativeLinksTests: XCTestCase {
    func testRoutesRejectOtherOriginsAndCredentials() {
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/notes/abc123")!), .note("abc123"))
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/@friend@remote.example")!), .handle("friend", "remote.example"))
        for value in ["https://bolubo.com.evil.example/notes/abc", "https://bad@bolubo.com/notes/abc", "http://bolubo.com/notes/abc", "https://bolubo.com:444/notes/abc", "https://bolubo.com/notes/a/b"] { XCTAssertNil(NativeLink(URL(string: value)!)) }
        XCTAssertNil(NativeLink.publicURL("javascript:alert(1)")); XCTAssertNil(NativeLink.publicURL("file:///tmp/secret"))
    }
    func testLinkificationPreservesCodeAndExistingLinks() {
        XCTAssertEqual(NativeLink.linkedText("`@friend #tag` [@x](https://example.com) https://example.com/@u"), "`@friend #tag` [@x](https://example.com) <https://example.com/@u>")
        let text = NativeLink.linkedText("@friend #中文话题 user@example.com")
        XCTAssertTrue(text.contains("[@friend](https://bolubo.com/@friend)")); XCTAssertTrue(text.contains("[#中文话题](https://bolubo.com/tags/")); XCTAssertTrue(text.hasSuffix("user@example.com"))
    }
    func testCrossSiteHandlesAndPortValidation() {
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/@alice-bob@mastodon.social")!), .handle("alice-bob", "mastodon.social"))
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/@john.doe@sub-1.remote.example")!), .handle("john.doe", "sub-1.remote.example"))
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/@a-b.c@remote.example:8443")!), .handle("a-b.c", "remote.example:8443"))
        XCTAssertEqual(NativeLink(URL(string: "https://bolubo.com/@system.actor")!), .handle("system.actor", nil))

        let longUsername = String(repeating: "a", count: 129)
        for invalid in [
            "https://bolubo.com/@-a@remote.example",
            "https://bolubo.com/@a.@remote.example",
            "https://bolubo.com/@.a@remote.example",
            "https://bolubo.com/@a-@remote.example",
            "https://bolubo.com/@a@remote.example.",
            "https://bolubo.com/@a@remote..example",
            "https://bolubo.com/@a@localhost",
            "https://bolubo.com/@a@remote.example:0",
            "https://bolubo.com/@a@remote.example:65536",
            "https://bolubo.com/@a@-bad.example",
            "https://bolubo.com/@a@bad-.example",
            "https://bolubo.com/@a@b@c.example",
            "https://bolubo.com/@\(longUsername)@remote.example",
        ] {
            XCTAssertNil(NativeLink(URL(string: invalid)!), "Expected invalid handle URL to be rejected: \(invalid)")
        }
    }
    func testLinkedTextFederatedHandlesAndTrailingPunctuation() {
        XCTAssertEqual(
            NativeLink.linkedText("@alice-bob@mastodon.social."),
            "[@alice-bob@mastodon.social](https://bolubo.com/@alice-bob@mastodon.social)."
        )
        XCTAssertEqual(
            NativeLink.linkedText("@john.doe@remote.example。"),
            "[@john.doe@remote.example](https://bolubo.com/@john.doe@remote.example)。"
        )
        XCTAssertEqual(
            NativeLink.linkedText("@a-b.c@remote.example:8443"),
            "[@a-b.c@remote.example:8443](https://bolubo.com/@a-b.c@remote.example:8443)"
        )
        XCTAssertEqual(
            NativeLink.linkedText("@a-b.c@remote.example:8443."),
            "[@a-b.c@remote.example:8443](https://bolubo.com/@a-b.c@remote.example:8443)."
        )
        XCTAssertEqual(
            NativeLink.linkedText("@friend@remote.example: hello"),
            "[@friend@remote.example](https://bolubo.com/@friend@remote.example): hello"
        )
        XCTAssertEqual(
            NativeLink.linkedText("@friend@remote.example:你好"),
            "[@friend@remote.example](https://bolubo.com/@friend@remote.example):你好"
        )
        XCTAssertEqual(
            NativeLink.linkedText("@alice:hello"),
            "[@alice](https://bolubo.com/@alice):hello"
        )
        for untouched in [
            "@friend@bad..host",
            "@friend@localhost",
            "@friend@remote.example:99999",
            "@alice.@remote.example",
            "@-alice@mastodon.social",
            "@friend@sub.bad_host.example",
            "@friend@remote.example_extra",
            "@a-b.c@remote.example:8443abc",
            "@a-b.c@remote.example:8443:9999",
            "@a-b.c@remote.example:8443.5",
            "@a-b.c@remote.example:abc",
        ] {
            XCTAssertEqual(NativeLink.linkedText(untouched), untouched, "Malformed remote handle must not partially link: \(untouched)")
        }
    }
    func testLinkedTextCJKAdjacentURLsBalancedParensAndExistingAutolinks() {
        XCTAssertEqual(NativeLink.linkedText("看看https://example.com/path你好"), "看看<https://example.com/path>你好")
        XCTAssertEqual(NativeLink.linkedText("详见https://bolubo.com/notes/abc123。"), "详见<https://bolubo.com/notes/abc123>。")
        XCTAssertEqual(NativeLink.linkedText("访问https://example.com/page."), "访问<https://example.com/page>.")
        XCTAssertEqual(NativeLink.linkedText("(https://example.com/page)."), "(<https://example.com/page>).")
        XCTAssertEqual(
            NativeLink.linkedText("https://en.wikipedia.org/wiki/Swift_(programming_language)."),
            "<https://en.wikipedia.org/wiki/Swift_(programming_language)>."
        )
        XCTAssertEqual(
            NativeLink.linkedText("(https://en.wikipedia.org/wiki/Swift_(programming_language))."),
            "(<https://en.wikipedia.org/wiki/Swift_(programming_language)>)."
        )
        XCTAssertEqual(NativeLink.linkedText("[https://example.com/a]"), "[<https://example.com/a>]")
        XCTAssertEqual(NativeLink.linkedText("https://[2001:db8::1]/test."), "<https://[2001:db8::1]/test>.")
        XCTAssertEqual(NativeLink.linkedText("<https://example.com/already>"), "<https://example.com/already>")
        for protectedMarkdown in [
            "[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language)#History)",
            "[go](https://example.com/go_(v2)?to=https://target.example)",
            "[u](https://example.com/a_(b)-@alice@mastodon.social)",
            "[Docs](<https://example.com/a_(b)/:party:>)",
            "``https://example.com/a @alice``",
            "``use `https://example.com/a` and @alice``",
        ] {
            XCTAssertEqual(NativeLink.linkedText(protectedMarkdown), protectedMarkdown, "Protected Markdown/code span must stay intact: \(protectedMarkdown)")
        }
        XCTAssertEqual(
            NativeLink.linkedText("``a`` @alice ``b``"),
            "``a`` [@alice](https://bolubo.com/@alice) ``b``"
        )
        let fenced = "```\n@alice-bob@mastodon.social\nhttps://example.com/in-code\n```"
        XCTAssertEqual(NativeLink.linkedText(fenced), fenced)
    }
    func testCustomEmojiParsingNormalizationAndRemoteIsolation() {
        let local = CustomEmoji.parse(":blobcat@.:")
        XCTAssertEqual(local, CustomEmoji.Shortcode(name: "blobcat", host: nil))
        XCTAssertEqual(local?.isLocal, true)
        XCTAssertEqual(local?.lookupKey, "blobcat")
        XCTAssertEqual(local?.canonicalReaction, ":blobcat:")

        let remote = CustomEmoji.parse(":blob-cat@misskey.io:")
        XCTAssertEqual(remote, CustomEmoji.Shortcode(name: "blob-cat", host: "misskey.io"))
        XCTAssertEqual(remote?.isLocal, false)
        XCTAssertEqual(remote?.lookupKey, "blob-cat@misskey.io")
        XCTAssertEqual(remote?.canonicalReaction, ":blob-cat@misskey.io:")

        XCTAssertEqual(
            CustomEmoji.parse(":test@remote.example:8443:"),
            CustomEmoji.Shortcode(name: "test", host: "remote.example:8443")
        )
        XCTAssertNil(CustomEmoji.parse(":bad@localhost:"))
        XCTAssertNil(CustomEmoji.parse(":bad@remote..example:"))
        XCTAssertNil(CustomEmoji.parse("❤️"))

        XCTAssertEqual(CustomEmoji.normalizedReaction(":blobcat@.:"), ":blobcat:")
        XCTAssertEqual(CustomEmoji.normalizedReaction(":blob-cat@misskey.io:"), ":blob-cat@misskey.io:")
        XCTAssertEqual(CustomEmoji.normalizedReaction("❤️"), "❤️")

        XCTAssertTrue(CustomEmoji.sameReaction(":blobcat@.:", ":blobcat:"))
        XCTAssertFalse(CustomEmoji.sameReaction(":blobcat@other.host:", ":blobcat:"))
        XCTAssertTrue(CustomEmoji.sameReaction("❤️", "❤️"))
        XCTAssertTrue(CustomEmoji.sameReaction(nil, nil))
        XCTAssertFalse(CustomEmoji.sameReaction(nil, ":blobcat:"))

        let remoteEmojis: JSONValue = .object([
            "blob-cat@misskey.io": .string("https://misskey.io/emoji/blob-cat.png"),
            "empty_remote@misskey.io": .string(""),
            "local_override@.": .string("https://bolubo.com/emoji/override.png"),
            "empty_local": .string(""),
            "empty_local@.": .string(""),
        ])
        var localLookupCalled = false
        XCTAssertEqual(
            CustomEmoji.urlString(for: ":blob-cat@misskey.io:", remoteEmojis: remoteEmojis) { _ in
                localLookupCalled = true
                return "https://bolubo.com/emoji/wrong-local.png"
            },
            "https://misskey.io/emoji/blob-cat.png"
        )
        XCTAssertFalse(localLookupCalled)

        XCTAssertNil(
            CustomEmoji.urlString(for: ":missing@misskey.io:", remoteEmojis: remoteEmojis) { _ in
                localLookupCalled = true
                return "https://bolubo.com/emoji/wrong-local.png"
            },
            "Remote emoji shortcode must never fall back to local emoji lookup"
        )
        XCTAssertFalse(localLookupCalled)

        XCTAssertNil(
            CustomEmoji.urlString(for: ":empty_remote@misskey.io:", remoteEmojis: remoteEmojis) { _ in
                localLookupCalled = true
                return "https://bolubo.com/emoji/wrong-local.png"
            },
            "Empty remote emoji URL must return nil without invoking local lookup"
        )
        XCTAssertFalse(localLookupCalled)

        XCTAssertEqual(
            CustomEmoji.urlString(for: ":local_override:", remoteEmojis: remoteEmojis) { _ in "https://bolubo.com/emoji/fallback.png" },
            "https://bolubo.com/emoji/override.png"
        )
        XCTAssertEqual(
            CustomEmoji.urlString(for: ":empty_local:", remoteEmojis: remoteEmojis) { name in
                name == "empty_local" ? "https://bolubo.com/emoji/empty-local-fallback.png" : nil
            },
            "https://bolubo.com/emoji/empty-local-fallback.png"
        )
        XCTAssertEqual(
            CustomEmoji.urlString(for: ":blobcat@.:", remoteEmojis: .null) { name in
                name == "blobcat" ? "https://bolubo.com/emoji/blobcat.png" : nil
            },
            "https://bolubo.com/emoji/blobcat.png"
        )
    }
    func testCustomEmojiPartsPreservesURLsCodeAndTimestamps() {
        XCTAssertEqual(CustomEmoji.parts(in: ""), [])
        XCTAssertEqual(
            CustomEmoji.parts(in: "https://en.wikipedia.org/wiki/Help:Foo:Bar"),
            ["https://en.wikipedia.org/wiki/Help:Foo:Bar"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "see https://en.wikipedia.org/wiki/Help:Foo:Bar :party:!"),
            ["see https://en.wikipedia.org/wiki/Help:Foo:Bar ", ":party:", "!"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "code `:party:` and ```\n:party:\n``` and :party:"),
            ["code `:party:` and ```\n:party:\n``` and ", ":party:"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[Help:Foo:Bar](https://example.com/Help:Foo:Bar) <https://example.com/Help:Foo:Bar>"),
            ["[Help:Foo:Bar](https://example.com/Help:Foo:Bar) <https://example.com/Help:Foo:Bar>"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[Docs](https://example.com/a_(b)/:party:)"),
            ["[Docs](https://example.com/a_(b)/:party:)"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[Docs](<https://example.com/a_(b)/:party:>)"),
            ["[Docs](<https://example.com/a_(b)/:party:>)"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "``:party:``"),
            ["``:party:``"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "``use `x` and :party:``"),
            ["``use `x` and :party:``"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "``a`` :party: ``b``"),
            ["``a`` ", ":party:", " ``b``"]
        )
        XCTAssertEqual(CustomEmoji.parts(in: "12:34:56"), ["12:34:56"])
        XCTAssertEqual(CustomEmoji.parts(in: ":a::b:"), [":a:", ":b:"])
        XCTAssertEqual(CustomEmoji.parts(in: "哈哈:party:你好"), ["哈哈", ":party:", "你好"])
        XCTAssertEqual(
            CustomEmoji.parts(in: "hi :blobcat@.: and :blob-cat@misskey.io:!"),
            ["hi ", ":blobcat@.:", " and ", ":blob-cat@misskey.io:", "!"]
        )
    }

    func testIdentifierRejectsEmptyAndTrailingNewline() {
        XCTAssertTrue(NativeLink.identifier("abc123"))
        XCTAssertTrue(NativeLink.identifier("Z9"))
        for invalid in ["", "abc\n", "abc_1", "abc-1", "中文"] {
            XCTAssertFalse(NativeLink.identifier(invalid), "Expected invalid identifier to be rejected: \(invalid.debugDescription)")
        }
    }

    func testLinkedTextPortTrailingColonAndMalformedHandles() {
        let validCases: [(String, String)] = [
            ("@alice@remote.example:8443:", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443):"),
            ("@alice@remote.example:8443: hello", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443): hello"),
            ("@alice@remote.example:8443:你好", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443):你好"),
            ("@alice@remote.example:8443:)", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443):)"),
            ("@alice@remote.example:8443:-)", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443):-)"),
            ("@alice@remote.example:8443:.", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443):."),
            ("@alice@remote.example:8443.:", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443).:"),
            ("@alice@remote.example:8443::", "[@alice@remote.example:8443](https://bolubo.com/@alice@remote.example:8443)::"),
            ("@friend@remote.example:-)", "[@friend@remote.example](https://bolubo.com/@friend@remote.example):-)"),
            ("@system.actor.", "[@system.actor](https://bolubo.com/@system.actor)."),
            ("@alice@remote.example你好", "[@alice@remote.example](https://bolubo.com/@alice@remote.example)你好"),
            ("😀@alice", "😀[@alice](https://bolubo.com/@alice)"),
            ("👨‍👩‍👧‍👦@alice", "👨‍👩‍👧‍👦[@alice](https://bolubo.com/@alice)"),
            ("@alicehttps://example.com/a", "@alice<https://example.com/a>"),
        ]
        for (input, expected) in validCases {
            XCTAssertEqual(NativeLink.linkedText(input), expected, "Unexpected linkedText for: \(input)")
        }

        for untouched in [
            "@alice@remote.example::8443",
            "@alice@remote.example.:8443",
            "@a-b.c@remote.example:8443::9999",
            "@a-b.c@remote.example:8443-foo",
            "@a-b.c@remote.example:8443_1",
            "@alice@remote.example:0",
            "@alice@remote.example:65536",
            "@alice@remote.example:000080",
            "/@alice",
            "@@alice",
            "@alice.@bob",
            "看@alice",
            ":party:",
            ":blob-cat@misskey.io:",
            ":blob-cat-@misskey.io:",
        ] {
            XCTAssertEqual(NativeLink.linkedText(untouched), untouched, "Must stay untouched: \(untouched)")
        }
    }

    func testUnclosedAndMultiBacktickCodeSpans() {
        XCTAssertEqual(
            NativeLink.linkedText("``unclosed `https://example.com/a`"),
            "``unclosed `https://example.com/a`"
        )
        XCTAssertEqual(
            NativeLink.linkedText("`` `@alice`"),
            "`` `@alice`"
        )
        XCTAssertEqual(
            NativeLink.linkedText("`` @alice `https://example.com/a`"),
            "`` [@alice](https://bolubo.com/@alice) `https://example.com/a`"
        )
        XCTAssertEqual(
            NativeLink.linkedText("``` @alice `https://example.com/a`"),
            "``` [@alice](https://bolubo.com/@alice) `https://example.com/a`"
        )
        XCTAssertEqual(
            NativeLink.linkedText("```` ``https://example.com`` ```` @alice ```` ``@bob`` ````"),
            "```` ``https://example.com`` ```` [@alice](https://bolubo.com/@alice) ```` ``@bob`` ````"
        )
        XCTAssertEqual(
            NativeLink.linkedText("`` ` `` @alice `` ` ``"),
            "`` ` `` [@alice](https://bolubo.com/@alice) `` ` ``"
        )
        XCTAssertEqual(
            NativeLink.linkedText("`unclosed\n`https://example.com/a`"),
            "`unclosed\n`https://example.com/a`"
        )
        XCTAssertEqual(
            NativeLink.linkedText("`unclosed\r\n`@alice`"),
            "`unclosed\r\n`@alice`"
        )

        XCTAssertEqual(
            CustomEmoji.parts(in: "``unclosed `:party:`"),
            ["``unclosed `:party:`"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "`` :party: `:other:`"),
            ["`` ", ":party:", " `:other:`"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "``` :party: `:other:`"),
            ["``` ", ":party:", " `:other:`"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "```` ``:party:`` ```` :ok: ```` ``:nope:`` ````"),
            ["```` ``:party:`` ```` ", ":ok:", " ```` ``:nope:`` ````"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "`unclosed\n`:party:`"),
            ["`unclosed\n`:party:`"]
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "`unclosed\r\n`:party:`"),
            ["`unclosed\r\n`:party:`"]
        )
    }

    func testMarkdownLinksBracketPrefixNestedParensAndUnicodeWhitespace() {
        XCTAssertEqual(
            NativeLink.linkedText("[prefix @alice [B](https://b.com/y)"),
            "[prefix [@alice](https://bolubo.com/@alice) [B](https://b.com/y)"
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[prefix :party: [B](https://b.com/y)"),
            ["[prefix ", ":party:", " [B](https://b.com/y)"]
        )
        XCTAssertEqual(
            NativeLink.linkedText("[W](https://ex.com/a_(b_(c_(d)))/@alice)"),
            "[W](https://ex.com/a_(b_(c_(d)))/@alice)"
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[W](https://ex.com/a_(b_(c_(d)))/:party:)"),
            ["[W](https://ex.com/a_(b_(c_(d)))/:party:)"]
        )
        XCTAssertEqual(
            NativeLink.linkedText("[a](https://example.com/a_(b) and [B](https://b.com/y)"),
            "[a](<https://example.com/a_(b)> and [B](https://b.com/y)"
        )
        XCTAssertEqual(
            CustomEmoji.parts(in: "[a](https://example.com/a_(b) and :party: [B](https://b.com/y)"),
            ["[a](https://example.com/a_(b) and ", ":party:", " [B](https://b.com/y)"]
        )
        XCTAssertEqual(
            NativeLink.linkedText("[Docs](<https://example.com/a (b)/@alice/:party:>)"),
            "[Docs](<https://example.com/a (b)/@alice/:party:>)"
        )
        XCTAssertEqual(
            NativeLink.linkedText("[a](https://example.com/a\u{3000}@alice)"),
            "[a](<https://example.com/a>\u{3000}[@alice](https://bolubo.com/@alice))"
        )
    }

    func testTrimURLTokenEdgeCasesAndLinearStress() {
        let empty = NativeLink.trimURLToken("")
        XCTAssertEqual(empty.cleaned, "")
        XCTAssertEqual(empty.trailing, "")

        let cases: [(String, String, String)] = [
            ("https://example.com/a).", "https://example.com/a", ")."),
            ("https://[2001:db8::1]]", "https://[2001:db8::1]", "]"),
            ("https://example.com/a))", "https://example.com/a", "))"),
            ("https://example.com/a.)", "https://example.com/a", ".)"),
            ("https://example.com/a').", "https://example.com/a", "')."),
            ("https://example.com/a([", "https://example.com/a([", ""),
            ("https://example.com/(a.)", "https://example.com/(a.)", ""),
            ("https://example.com/a]).", "https://example.com/a", "])."),
        ]
        for (input, cleaned, trailing) in cases {
            let trimmed = NativeLink.trimURLToken(input)
            XCTAssertEqual(trimmed.cleaned, cleaned, "Unexpected cleaned URL for \(input)")
            XCTAssertEqual(trimmed.trailing, trailing, "Unexpected trailing suffix for \(input)")
        }

        let stress = "https://example.com/" + String(repeating: "(", count: 2500) + String(repeating: ")", count: 5000)
        let stressTrimmed = NativeLink.trimURLToken(stress)
        XCTAssertEqual(
            stressTrimmed.cleaned,
            "https://example.com/" + String(repeating: "(", count: 2500) + String(repeating: ")", count: 2500)
        )
        XCTAssertEqual(stressTrimmed.trailing, String(repeating: ")", count: 2500))
    }

    func testCustomEmojiPartsBoundariesAndLosslessInvariant() {
        let vectors: [(String, [String])] = [
            (":name@remote.host:8443:", [":name@remote.host:8443:"]),
            (":name@remote.host::b:", [":name@remote.host:", ":b:"]),
            (":name@remote.host:8443::b:", [":name@remote.host:8443:", ":b:"]),
            (":name@bad..host:", [":name@bad..host:"]),
            (":name@localhost:", [":name@localhost:"]),
            (":name@remote.example:0:", [":name@remote.example:0:"]),
            (":name@remote.example:65536:", [":name@remote.example:65536:"]),
            (":name@remote.example:000080:", [":name@remote.example:000080:"]),
            (":name@remote.example:8443", [":name@remote.example:8443"]),
            (":party:https://example.com/a", [":party:https://example.com/a"]),
            (":party: https://example.com/a", [":party:", " https://example.com/a"]),
            ("08:30", ["08:30"]),
            ("1:2:3", ["1:2:3"]),
            (":foo:bar:", [":foo:bar:"]),
            (":::party:::", ["::", ":party:", "::"]),
            ("a:party:", ["a:party:"]),
            (":party:9", [":party:9"]),
            ("_:party:_", ["_", ":party:", "_"]),
            ("😀:party:👨‍👩‍👧‍👦", ["😀", ":party:", "👨‍👩‍👧‍👦"]),
        ]
        for (input, expected) in vectors {
            let actual = CustomEmoji.parts(in: input)
            XCTAssertEqual(actual, expected, "Unexpected CustomEmoji.parts for: \(input)")
            XCTAssertEqual(actual.joined(), input, "Lossless join invariant broken for: \(input)")
            XCTAssertFalse(actual.contains(""), "Empty segment emitted for: \(input)")
        }
    }

    func testMarkdownSpanScannerPartitionAndAdversarialPayloads() {
        let sample = "hi `code` [link](https://example.com/a_(b_(c))) <https://a.example> https://b.example/path end"
        let spans = MarkdownSpanScanner.scan(sample)
        XCTAssertEqual(spans.first?.range.lowerBound, 0)
        XCTAssertEqual(spans.last?.range.upperBound, sample.unicodeScalars.count)
        for index in spans.indices {
            XCTAssertFalse(spans[index].range.isEmpty)
            if index > 0 {
                XCTAssertEqual(spans[index].range.lowerBound, spans[index - 1].range.upperBound)
                if case .plain = spans[index], case .plain = spans[index - 1] {
                    XCTFail("Adjacent plain spans must be coalesced")
                }
            }
        }

        let adversarialPayloads = [
            String(repeating: "[", count: 2000) + "](" + String(repeating: "(a)", count: 666) + "x",
            String(repeating: "[", count: 2500) + "](<" + String(repeating: "a", count: 2500),
            String(repeating: "[a](", count: 1000),
        ]
        for payload in adversarialPayloads {
            XCTAssertEqual(NativeLink.linkedText(payload), payload)
            XCTAssertEqual(CustomEmoji.parts(in: payload), [payload])
        }
    }
}
