"""Static source contracts for C124 Wave 2 full-codebase audit fixes (18 P1 fixes + #D-10 retention + bench SHA-1 integrity).

Not a substitute for macOS XCTest (PUBOCoreTests), iOS Simulator UI tests, or physical-device verification.
"""
import ast
import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Wave2AuditContracts(unittest.TestCase):
    def assertOrdered(self, text: str, snippets: list[str], label: str = '') -> None:
        cursor = 0
        for snippet in snippets:
            idx = text.find(snippet, cursor)
            self.assertNotEqual(
                idx,
                -1,
                f'Missing or out-of-order snippet ({label}): {snippet!r} after offset {cursor}',
            )
            cursor = idx + len(snippet)

    def test_wave2_1_compose_trim_suggestions_and_draft_keys(self):
        # #C-02: trim-before-assign body["text"] in ComposeView.send()
        compose = (ROOT / 'App/Features/ComposeView.swift').read_text()
        send_fn = compose.split('private func send() async {', 1)[1].split('private func openCamera() async {', 1)[0]
        self.assertOrdered(
            send_fn,
            [
                'flushComposerText()',
                'let trimmedText = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)',
                'guard !trimmedText.isEmpty || !draft.files.isEmpty || renote != nil || draft.poll != nil else { return }',
                'if !trimmedText.isEmpty { body["text"] = .string(trimmedText) }',
            ],
            label='C-02 ComposeView.send',
        )
        self.assertNotIn('if !draft.text.isEmpty { body["text"]', compose)

        # #C-03: trailing suggestion whitespace boundary, UTF-16 selection sync, IME flush & empty guards
        social_parity = (ROOT / 'Sources/PUBOCore/SocialParity.swift').read_text()
        text_insertion = social_parity.split('public enum TextInsertion {', 1)[1].split('public enum NoteContext {', 1)[0]
        self.assertIn(
            'text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isWhitespace }).last ?? ""',
            text_insertion,
        )
        self.assertOrdered(
            text_insertion,
            [
                'public static func applyTrailingSuggestion(_ suggestion: String, to text: inout String, selection: inout NSRange)',
                'let token = trailingSuggestionToken(in: text)',
                'guard !token.isEmpty else { return }',
                'selection = NSRange(location: (text as NSString).length, length: 0)',
            ],
            label='C-03 TextInsertion.applyTrailingSuggestion',
        )

        compose_extras = (ROOT / 'App/Features/ComposeExtras.swift').read_text()
        suggestions = compose_extras.split('struct ComposeSuggestions: View {', 1)[1]
        self.assertIn('@Binding var selection: NSRange', suggestions)
        self.assertIn('private var suffix: String { TextInsertion.trailingSuggestionToken(in: text) }', suggestions)
        self.assertOrdered(
            suggestions,
            [
                'if let live = KeyboardControl.flushActiveTextView(matching: "compose.text"), live != text {',
                'TextInsertion.applyTrailingSuggestion(value, to: &text, selection: &selection)',
            ],
            label='C-03 ComposeSuggestions flush before replace',
        )
        self.assertIn('guard let username = user["username"].string, !username.isEmpty else { return nil }', suggestions)
        self.assertIn('user["host"].string.flatMap { $0.isEmpty ? nil : "@" + $0 }', suggestions)
        self.assertIn(r'response.array.compactMap(\.string).filter { !$0.isEmpty }.map { "#" + $0 }', suggestions)
        self.assertNotIn(r'.split(whereSeparator: \.isWhitespace)', suggestions)
        self.assertIn('ComposeSuggestions(text: $draft.text, selection: $textSelection)', compose)

        # #C-07: distinct draft keys wired via ComposePrivacy.draftKey
        privacy = (ROOT / 'Sources/PUBOCore/ComposePrivacy.swift').read_text()
        draft_key_fn = privacy.split('public static func draftKey(', 1)[1].split('private static func unique(', 1)[0]
        self.assertOrdered(
            draft_key_fn,
            [
                'if let replyID, !replyID.isEmpty { return "compose-reply-" + replyID }',
                'if let quoteID, !quoteID.isEmpty { return "compose-quote-" + quoteID }',
                'if let channelID, !channelID.isEmpty { return "compose-channel-" + channelID }',
                'return "compose-new"',
            ],
            label='C-07 ComposePrivacy.draftKey',
        )
        self.assertIn(
            'private var key: String { ComposePrivacy.draftKey(replyID: replyTo?.id, quoteID: renote?.id, channelID: channelID) }',
            compose,
        )

    def test_wave2_1_compose_close_disabled_uploads_and_keyboard_order(self):
        compose = (ROOT / 'App/Features/ComposeView.swift').read_text()

        # #C-04: non-trapping close flow with empty-draft fast path and discard alert
        self.assertIn('@State private var confirmDiscardClose = false', compose)
        empty_draft = compose.split('private var isEmptyDraft: Bool {', 1)[1].split('private var needsWarningAnnotation', 1)[0]
        for required in [
            'draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty',
            'draft.cw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty',
            'draft.files.isEmpty',
            'draft.poll == nil',
            'draft.scheduledAt == nil',
            'draft.outcome == "ready"',
        ]:
            self.assertIn(required, empty_draft)
        close_fn = compose.split('private func closeComposer() {', 1)[1].split('private func upload(', 1)[0]
        self.assertOrdered(
            close_fn,
            [
                'flushComposerText()',
                'if isEmptyDraft {',
                'dismissKeyboard()',
                'dismiss()',
                'if save() {',
                'confirmDiscardClose = true',
            ],
            label='C-04 closeComposer',
        )
        self.assertIn('Button { closeComposer() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }', compose)
        self.assertIn('if !embedded { Button("保存并关闭") { closeComposer() } }', compose)
        self.assertIn('.alert("草稿保存失败", isPresented: $confirmDiscardClose)', compose)
        self.assertIn('Button("放弃更改并关闭", role: .destructive) { dismissKeyboard(); dismiss() }', compose)

        # #C-05: disabled guards on visibility/schedule/recovery controls and post-send reset order
        for required in [
            'Button("移除") { draft.visibleUsers?.removeAll { $0.id == user.id }; save() }.disabled(!editable)',
            'DatePicker("发布时间", selection: Binding(get: { draft.scheduledAt ?? Date().addingTimeInterval(3600) }, set: { draft.scheduledAt = $0; save() }), in: Date()..., displayedComponents: [.date, .hourAndMinute]).disabled(!editable)',
            'Button("取消定时") { draft.scheduledAt = nil; save() }.disabled(!editable)',
            'Button("已核对记录，恢复手动提交") { confirmRetry = true }.disabled(busy)',
            'Button("确认恢复手动提交") { guard !busy else { return }; draft.outcome = "ready"; save() }',
        ]:
            self.assertIn(required, compose)
        send_fn = compose.split('private func send() async {', 1)[1].split('private func openCamera() async {', 1)[0]
        self.assertOrdered(
            send_fn,
            [
                'draft = ComposeDraft()',
                'textSelection = NSRange(location: 0, length: 0)',
                'error = nil',
                'applyPrivacy(seedReplyRecipients: true)',
                'save()',
                'onSent()',
            ],
            label='C-05 post-send reset',
        )

        # #C-06: serialized upload cancellation, synchronous selection reset, MEDIA_UNREADABLE & bounds
        on_change_selected = compose.split('.onChange(of: selected)', 1)[1].split('.onDisappear { uploadTask?.cancel() }', 1)[0]
        self.assertOrdered(
            on_change_selected,
            [
                'guard !values.isEmpty else { return }',
                'selected = []',
                'let previous = uploadTask',
                'previous?.cancel()',
                'uploadTask = Task {',
                'if let previous { await previous.value }',
                'guard !Task.isCancelled else { return }',
                'await upload(values)',
            ],
            label='C-06 onChange(of: selected)',
        )
        camera_capture = compose.split('CameraCapture { result in', 1)[1].split('.photosPicker(', 1)[0]
        self.assertOrdered(
            camera_capture,
            [
                'let previous = uploadTask',
                'previous?.cancel()',
                'uploadTask = Task {',
                'if let previous { await previous.value }',
                'guard !Task.isCancelled else { return }',
                'await uploadCapture(result)',
            ],
            label='C-06 CameraCapture serialization',
        )
        upload_fn = compose.split('private func upload(_ items: [PhotosPickerItem]) async {', 1)[1].split('private func send() async {', 1)[0]
        self.assertGreaterEqual(upload_fn.count('draft.files.count < 16'), 2)
        for required in [
            'guard draft.files.count < 16 else { break }',
            'throw APIError(code: "MEDIA_UNREADABLE"',
            'guard !file.id.isEmpty else { throw APIError.uncertain }',
            'if !draft.files.contains(where: { $0.id == file.id }) { draft.files.append(file) }',
            '} catch is CancellationError {',
            '} catch let urlError as URLError where urlError.code == .cancelled {',
            'guard !Task.isCancelled, epoch == session.generation else { return }',
        ]:
            self.assertIn(required, upload_fn)
        upload_capture_fn = compose.split('private func uploadCapture(', 1)[1]
        self.assertGreaterEqual(upload_capture_fn.count('draft.files.count < 16'), 2)
        for required in [
            'guard !file.id.isEmpty else { throw APIError.uncertain }',
            'if !draft.files.contains(where: { $0.id == file.id }) { draft.files.append(file) }',
            '} catch is CancellationError {',
            '} catch let urlError as URLError where urlError.code == .cancelled {',
        ]:
            self.assertIn(required, upload_capture_fn)

        # #C-08: KeyboardControl flush strictly before editingText = false and dismiss()
        flush_fn = compose.split('private func flushComposerText() {', 1)[1].split('private func dismissKeyboard() {', 1)[0]
        self.assertIn('KeyboardControl.flushActiveTextView(matching: "compose.text")', flush_fn)
        dismiss_fn = compose.split('private func dismissKeyboard() {', 1)[1].split('private func closeComposer() {', 1)[0]
        self.assertOrdered(
            dismiss_fn,
            [
                'flushComposerText()',
                'editingText = false',
                'KeyboardControl.dismiss()',
            ],
            label='C-08 flush-before-dismiss',
        )
        for required in [
            'Button { dismissKeyboard(); Task { await send() } }',
            'Button { dismissKeyboard() } label: { Image(systemName: "keyboard.chevron.compact.down")',
            'Button { flushComposerText(); TextInsertion.insert(" #", into: &draft.text, selection: &textSelection); editingText = true }',
            'Button { flushComposerText(); TextInsertion.insert(" @", into: &draft.text, selection: &textSelection); editingText = true }',
            'Button { flushComposerText(); choosingEmoji = true }',
            'ReactionPicker { flushComposerText(); TextInsertion.insert($0, into: &draft.text, selection: &textSelection) }',
        ]:
            self.assertIn(required, compose)

    def test_wave2_2_timeline_cache_reconnect_anchor_renote_and_detail(self):
        state_src = (ROOT / 'Sources/PUBOCore/TimelineState.swift').read_text()
        timeline_src = (ROOT / 'App/Features/TimelineView.swift').read_text()

        # #C-09: replacing 24h cache resets stale rows & olderCursor while preserving deleted
        page_fn = state_src.split('public mutating func page(', 1)[1].split('public mutating func receive(', 1)[0]
        self.assertIn('replacing: Bool = false)', page_fn)
        self.assertOrdered(
            page_fn,
            [
                'let values = cleaned(items, accountID: accountID)',
                'if replacing && !older {',
                'notes = Records.merge([], values, limit: max(2_000, values.count))',
                'olderCursor = items.last?.id',
            ],
            label='C-09 TimelineState.page replacing',
        )
        self.assertNotIn('deleted.removeAll', page_fn)

        timeline_load = timeline_src.split('private func load(older: Bool = false, automatic: Bool = false) async {', 1)[1].split('struct NoteCard: View {', 1)[0]
        self.assertOrdered(
            timeline_load,
            [
                'let replacingCache = !older && cached',
                'if replacingCache || older || atTop || feed.notes.isEmpty {',
                'feed.page(result, older: older, preferences: selected, accountID: session.user?.id, replacing: replacingCache)',
                r'if replacingCache { visibleIDs.formIntersection(Set(feed.notes.map(\.id))) }',
            ],
            label='C-09 TimelineView.load replacingCache',
        )

        # #C-09 & #C-10: reconnect guards on !cached and resets error when !failedOlderRequest
        reconnect_fn = timeline_src.split('private func reconnect() async {', 1)[1].split('private func load(', 1)[0]
        self.assertOrdered(
            reconnect_fn,
            [
                'if !cached, let priorNewest {',
                '} while !finished && pages < 20',
                'if !failedOlderRequest { self.error = nil }',
            ],
            label='C-09/C-10 TimelineView.reconnect',
        )

        # #C-11: anchor/offset use timeline-composer and zero timeline-panels
        anchor_fns = timeline_src.split('private func updateOffset(', 1)[1].split('private func switchTimeline(', 1)[0]
        self.assertIn('if anchor == nil || anchor == "timeline-top" || anchor == "timeline-composer" { atTop = offset > -80 }', anchor_fns)
        self.assertIn('atTop = id == nil || id == "timeline-top" || id == "timeline-composer"', anchor_fns)
        self.assertNotIn('"timeline-panels"', timeline_src)

        # #C-12: NoteCard.renote busy guard, ComposePrivacy.resolve, and feedback separated from red error
        note_card = timeline_src.split('struct NoteCard: View {', 1)[1].split('struct NoteDetailView: View {', 1)[0]
        self.assertIn('@State private var feedback: String?', note_card)
        self.assertIn('if let feedback { Text(feedback).font(.caption).foregroundStyle(PUBOTheme.secondary) }', note_card)
        self.assertIn('if let error { Text(error).font(.caption).foregroundStyle(.red) }', note_card)
        self.assertIn('error = nil; feedback = wanted ? "已收藏" : "已取消收藏"', note_card)
        self.assertNotIn('error = "已转发"', note_card)
        self.assertNotIn('error = wanted ? "已收藏"', note_card)

        renote_fn = note_card.split('private func renote() async {', 1)[1]
        self.assertOrdered(
            renote_fn,
            [
                'guard !busy else { return }; busy = true; defer { busy = false }',
                'let privacy = ComposePrivacy.resolve(',
                '"renoteId": .string(shown.id)',
                '"visibility": .string(privacy.visibility)',
                '"localOnly": .bool(privacy.localOnly)',
                'if privacy.visibility == "specified" { body["visibleUserIds"] = .strings(privacy.recipientIDs) }',
                'error = nil; feedback = "已转发"',
            ],
            label='C-12 NoteCard.renote',
        )

        # #C-14: NoteDetailView checks loaded.id == noteID, ignores CancellationError, wires onReplySent & needsRefresh
        self.assertIn('var onReplySent: (() -> Void)? = nil', note_card)
        self.assertIn('ComposeView(replyTo: shown) { onReplySent?() }', note_card)
        note_detail = timeline_src.split('struct NoteDetailView: View {', 1)[1]
        self.assertIn('@State private var needsRefresh = false', note_detail)
        self.assertIn('NoteCard(note: note, detail: true, onReplySent: { Task { await load() } })', note_detail)
        self.assertIn('NoteCard(note: $0, onReplySent: { Task { await load() } })', note_detail)
        self.assertOrdered(
            note_detail,
            [
                'guard !busy else {',
                'if !older { needsRefresh = true }',
                'if needsRefresh {',
                'needsRefresh = false',
                'Task { await load() }',
                'guard loaded.id == noteID else { throw APIError.invalidResponse }',
                '} catch is CancellationError {',
            ],
            label='C-14 NoteDetailView.load',
        )

    def test_wave2_2_custom_emoji_native_links_and_rich_note_text(self):
        native_links = (ROOT / 'Sources/PUBOCore/NativeLinks.swift').read_text()

        # #C-18 & #D-13: zero-regex O(N) MarkdownSpanScanner & RichNoteText selection/link safety
        self.assertNotIn('NSRegularExpression', native_links)
        self.assertNotIn('.regularExpression', native_links)
        for required in [
            'internal enum MarkdownSpanScanner {',
            'static func scan(_ scalars: [Unicode.Scalar]) -> [MarkdownSpan]',
            'public static func isRemoteUsername(_ value: String) -> Bool',
            'public static func isRemoteHost(_ value: String) -> Bool',
            'public static func trimURLToken(_ token: String) -> (cleaned: String, trailing: String)',
            'private static func scanMention(',
            'private static func scanHashtag(',
        ]:
            self.assertIn(required, native_links)

        rich_note = (ROOT / 'App/Components/RichNoteText.swift').read_text()
        self.assertIn('if onTap == nil { context.coordinator.hadSelectionOnTouch = false }', rich_note)
        self.assertIn('coordinator.hadSelectionOnTouch = false', rich_note)
        self.assertIn(
            'guard interaction == .invokeDefaultAction, textView.selectedRange.length == 0 else { return false }',
            rich_note,
        )
        should_receive = rich_note.split('func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {', 1)[1].split('@objc func tap(', 1)[0]
        self.assertOrdered(
            should_receive,
            [
                'guard let view, onTap != nil else {',
                'hadSelectionOnTouch = false',
                'return false',
                'hadSelectionOnTouch = view.selectedRange.length > 0',
            ],
            label='D-13 RichNoteText shouldReceive',
        )
        tap_fn = rich_note.split('@objc func tap(_ recognizer: UITapGestureRecognizer) {', 1)[1].split('final class AnimatedTextView', 1)[0]
        self.assertOrdered(
            tap_fn,
            [
                'if let view, hadSelectionOnTouch || view.selectedRange.length > 0 {',
                'view.selectedRange = NSRange(location: 0, length: 0)',
                'return',
                'onTap?()',
            ],
            label='D-13 RichNoteText tap clears selection',
        )

        # #C-13: CustomEmoji unified normalization wired across all 5 consumers + emojiURLString contract
        custom_emoji = native_links.split('public enum CustomEmoji {', 1)[1]
        for required in [
            'public static func parse(_ token: String) -> Shortcode?',
            'if host == "." { return Shortcode(name: name, host: nil) }',
            'public static func normalizedReaction(_ reaction: String) -> String',
            'public static func sameReaction(_ lhs: String?, _ rhs: String?) -> Bool',
            'public static func urlString(for token: String, remoteEmojis: JSONValue, localLookup: (String) -> String?) -> String?',
            'public static func parts(in text: String) -> [String]',
        ]:
            self.assertIn(required, custom_emoji)

        timeline_state = (ROOT / 'Sources/PUBOCore/TimelineState.swift').read_text()
        note_stream_event = timeline_state.split('public struct NoteStreamEvent:', 1)[1].split('public struct TimelineState:', 1)[0]
        self.assertIn('CustomEmoji.sameReaction($0, reaction)', note_stream_event)
        self.assertIn('CustomEmoji.sameReaction(value["myReaction"].string, reaction)', note_stream_event)

        timeline_view = (ROOT / 'App/Features/TimelineView.swift').read_text()
        note_card = timeline_view.split('struct NoteCard: View {', 1)[1].split('struct NoteDetailView: View {', 1)[0]
        for required in [
            'CustomEmoji.sameReaction(previous, reaction)',
            'CustomEmoji.sameReaction(previous, value)',
            'CustomEmoji.normalizedReaction(value)',
            'CustomEmoji.sameReaction(verified["myReaction"].string, value)',
        ]:
            self.assertIn(required, note_card)

        timeline_rows = (ROOT / 'App/Components/TimelineRows.swift').read_text()
        self.assertIn('selected: CustomEmoji.sameReaction(note["myReaction"].string, reaction)', timeline_rows)
        self.assertIn('identifier: "note.reaction." + note.id + "." + reaction', timeline_rows)

        timeline_media = (ROOT / 'App/Components/TimelineMedia.swift').read_text()
        self.assertIn('CustomEmoji.urlString(for: reaction, remoteEmojis: emojis) { session.emojiURLString(named: $0) }', timeline_media)

        common_views = (ROOT / 'App/Components/CommonViews.swift').read_text()
        note_text = common_views.split('struct NoteText: View {', 1)[1].split('struct PublicMedia: View {', 1)[0]
        self.assertIn('for part in CustomEmoji.parts(in: text)', note_text)
        self.assertIn(
            'CustomEmoji.urlString(for: part, remoteEmojis: remoteEmojis, localLookup: { name in session.emojiURLString(named: name) })',
            note_text,
        )
        self.assertIn('session.emojiURLString(named: name)', common_views)

    def test_wave2_2_inline_emoji_public_media_guest_feed_and_bench_sha1(self):
        # #C-15: InlineEmojiStore per-key tasks + LRU eviction without images.removeAll() in load/store
        common_views = (ROOT / 'App/Components/CommonViews.swift').read_text()
        emoji_store = common_views.split('final class InlineEmojiStore {', 1)[1].split('struct NoteText: View {', 1)[0]
        self.assertIn('private var tasks: [String: Task<Void, Never>] = [:]', emoji_store)
        self.assertIn('private var accessOrder: [String] = []', emoji_store)
        store_load = emoji_store.split('func load(_ urls: [String: URL]) async {', 1)[1].split('private func touch(', 1)[0]
        self.assertIn('guard tasks[name] == nil else { continue }', store_load)
        self.assertIn('tasks[name] = task', store_load)
        self.assertNotIn('images.removeAll()', store_load)
        store_insert = emoji_store.split('private func store(', 1)[1]
        self.assertIn('let oldest = accessOrder.removeFirst()', store_insert)
        self.assertIn('images.removeValue(forKey: oldest)', store_insert)
        self.assertNotIn('images.removeAll()', store_insert)

        # #C-16: PublicMediaDownloader chunked ephemeral delegate & TempAttachmentRetention
        timeline_media = (ROOT / 'App/Components/TimelineMedia.swift').read_text()
        self.assertNotIn('for try await byte', timeline_media)
        for required in [
            'private final class PublicMediaDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable',
            'URLSessionConfiguration.ephemeral',
            'session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)',
            'func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data)',
            'PublicMediaDownloader.shared.data(url, limit: limit)',
        ]:
            self.assertIn(required, timeline_media)

        attachment_preview = (ROOT / 'App/Components/AttachmentPreview.swift').read_text()
        self.assertIn('private enum TempAttachmentRetention', attachment_preview)
        save_photo = attachment_preview.split('private func savePhoto() async {', 1)[1].split('struct PublicAttachmentPreview: View {', 1)[0]
        self.assertOrdered(
            save_photo,
            [
                'TempAttachmentRetention.begin(url)',
                'defer { TempAttachmentRetention.end(url) }',
                'PHPhotoLibrary.shared().performChanges',
            ],
            label='C-16 savePhoto TempAttachmentRetention',
        )
        public_preview = attachment_preview.split('struct PublicAttachmentPreview: View {', 1)[1]
        self.assertOrdered(
            public_preview,
            [
                'private func load() async {',
                'error = nil',
                'guard (!file["isSensitive"].bool || allowSensitive)',
                '} catch is CancellationError {',
            ],
            label='C-16 PublicAttachmentPreview.load',
        )
        self.assertIn('TempAttachmentRetention.removeOrDefer(localURL)', public_preview)

        # #C-17b: GuestFeed loadedContext, onDisappear busy reset, smart retry & raw olderCursor
        guest_feed = (ROOT / 'App/Features/GuestFeed.swift').read_text()
        for required in [
            '@State private var loadedContext: String?',
            '@State private var olderCursor: String?',
            'if !busy, let error { ErrorBanner(message: error) { Task { await load(reset: feed.notes.isEmpty) } } }',
            'guard loadedContext != context else { return }',
            '.onDisappear { requestID = UUID(); busy = false }',
            'if !reset, let id = olderCursor { fields["untilId"] = .string(id) }',
            'let nextCursor = raw.last?.id',
            'olderCursor = reset ? nextCursor : (nextCursor ?? olderCursor)',
            'loadedContext = requested',
            '} catch is CancellationError {',
        ]:
            self.assertIn(required, guest_feed)
        self.assertNotIn('feed.olderCursor', guest_feed)

        # Bench SHA-1: run.py SOURCES match live Git blob SHA-1s & TimelineView capture expression preserved
        bench_src = (ROOT / 'scripts/timeline-capture-bench/run.py').read_text()
        tree = ast.parse(bench_src)
        sources_dict = None
        for node in tree.body:
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    if isinstance(target, ast.Name) and target.id == 'SOURCES':
                        sources_dict = ast.literal_eval(node.value)
        self.assertIsInstance(sources_dict, dict)
        expected_paths = {
            'Package.swift',
            'Sources/PUBOCore/JSONValue.swift',
            'App/Features/TimelineView.swift',
            'Sources/PUBOCore/TimelineState.swift',
        }
        self.assertEqual(set(sources_dict.keys()), expected_paths)
        for rel_path, expected_sha in sources_dict.items():
            data = (ROOT / rel_path).read_bytes()
            actual_sha = hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()
            self.assertEqual(actual_sha, expected_sha, f'Git blob SHA-1 mismatch for {rel_path}')

        timeline_view = (ROOT / 'App/Features/TimelineView.swift').read_text()
        self.assertIn('TimelinePresentation.capturedIDs(feed.notes.filter { visibleIDs.contains($0.id) })', timeline_view)
        self.assertNotIn('experimentalCapturedIDs', timeline_view)

    def test_wave2_3_notifications_date_mark_read_follow_and_preferences(self):
        # #D-06: startOfDay toggle & calendar-aware full-day boundary (nextStart - 1ms)
        notifications = (ROOT / 'App/Features/NotificationsView.swift').read_text()
        self.assertIn(
            'options[tab, default: .init()].date = noteOptions.date == nil ? Calendar.current.startOfDay(for: Date()) : nil',
            notifications,
        )
        self.assertNotIn('noteOptions.date == nil ? Date() : nil', notifications)

        notif_feed = (ROOT / 'Sources/PUBOCore/NotificationFeed.swift').read_text()
        params_fn = notif_feed.split('public func parameters(', 1)[1].split('public func canLoadOlder(', 1)[0]
        for required in [
            'calendar: Calendar = .current',
            'let start = calendar.startOfDay(for: date)',
            'result["sinceDate"] = .number(floor(start.timeIntervalSince1970 * 1000))',
            'let nextStart = calendar.date(byAdding: .day, value: 1, to: start).map { calendar.startOfDay(for: $0) } ?? start.addingTimeInterval(86_400)',
            'result["untilDate"] = .number(floor(nextStart.timeIntervalSince1970 * 1000) - 1)',
        ]:
            self.assertIn(required, params_fn)

        # #D-07 & #D-08: markRead records local read immediately; follow-request respond guards generation & refreshes badges
        mark_read = notifications.split('private func markRead() async {', 1)[1].split('private func respond(', 1)[0]
        self.assertOrdered(
            mark_read,
            [
                'let epoch = session.generation',
                'guard epoch == session.generation else { return }',
                'session.recordNotificationsRead()',
                'Task { await session.refreshUnread() }',
                '!(error is CancellationError) && !Task.isCancelled',
            ],
            label='D-07 NotificationsView.markRead',
        )
        respond = notifications.split('private func respond(_ item: Record, accept: Bool) async {', 1)[1].split('private struct NotificationScrollTop', 1)[0]
        self.assertGreaterEqual(respond.count('guard epoch == session.generation else { return }'), 2)
        self.assertOrdered(
            respond,
            [
                'let epoch = session.generation',
                'guard epoch == session.generation else { return }',
                'await session.refreshUnread()',
                'await session.refreshFollowRequestBadge()',
                'guard epoch == session.generation else { return }',
                '!(error is CancellationError) && !Task.isCancelled',
            ],
            label='D-08 NotificationsView.respond',
        )

        # #D-09: unordered Set comparison, draft rebase before original update, and session.refreshUser()
        prefs_src = (ROOT / 'App/Features/NotificationPreferencesView.swift').read_text()
        notif_prefs = prefs_src.split('struct NotificationPreferencesView: View {', 1)[1].split('struct OlderNotesPrivacyView: View {', 1)[0]
        self.assertNotIn('fresh["emailNotificationTypes"] == original["emailNotificationTypes"]', notif_prefs)
        self.assertOrdered(
            notif_prefs,
            [
                r'guard Set(fresh["emailNotificationTypes"].array.compactMap(\.string)) == Set(original["emailNotificationTypes"].array.compactMap(\.string))',
                'if key == "emailNotificationTypes" {',
                r'return Set(confirmed[key].array.compactMap(\.string)) == Set(expected.array.compactMap(\.string))',
                'configs = confirmed["notificationRecieveConfig"].object',
                r'emailTypes = Set(confirmed["emailNotificationTypes"].array.compactMap(\.string))',
                'original = confirmed',
                'try? await session.refreshUser()',
            ],
            label='D-09 NotificationPreferencesView.save',
        )
        older_privacy = prefs_src.split('struct OlderNotesPrivacyView: View {', 1)[1].split('private struct OlderNotesThreshold: View {', 1)[0]
        self.assertOrdered(
            older_privacy,
            [
                'followers = checked["makeNotesFollowersOnlyBefore"]',
                'hidden = checked["makeNotesHiddenBefore"]',
                'original = checked',
                'try? await session.refreshUser()',
            ],
            label='D-09 OlderNotesPrivacyView.save',
        )

    def test_wave2_3_collections_retention_members_contacts_and_chat_routing(self):
        # #D-10 retention: CollectionsView explicitly retains .antenna remove-note parity
        collections = (ROOT / 'App/Features/CollectionsView.swift').read_text()
        self.assertIn(
            'if mine && (kind == .clip || kind == .antenna) { Button("从" + kind.title + "移除此帖", role: .destructive) { Task { await removeNote(note.id) } }.disabled(busy) }',
            collections,
        )
        self.assertIn('session.call(kind.base + "/remove-note", fields, mutation: true)', collections)

        # #D-11: CollectionMembersView row button styles & busy guards
        collection_editor = (ROOT / 'App/Features/CollectionEditor.swift').read_text()
        members_view = collection_editor.split('struct CollectionMembersView: View {', 1)[1]
        self.assertOrdered(
            members_view,
            [
                'NavigationLink { ProfileView(userID: user.id) }',
                '.buttonStyle(.plain)',
                'Button(row["withReplies"].bool ? "不接收此用户的回复" : "接收此用户的回复")',
                '.buttonStyle(.borderless)',
                '.disabled(busy)',
                'Button("移出列表", role: .destructive) { Task { await change("pull", user.id) } }.disabled(busy)',
            ],
            label='D-11 CollectionMembersView',
        )

        # #D-12: definite 4xx unlock in CollectionEditor & ContactsView + rename allowed & isolated under create uncertain
        editor_save = collection_editor.split('private func save() async {', 1)[1].split('struct CollectionMembersView: View {', 1)[0]
        self.assertOrdered(
            editor_save,
            [
                'if epoch == session.generation, let apiError = error as? APIError, apiError.code != "OUTCOME_UNKNOWN" {',
                'if (try? session.markPendingAction(pendingKey, pending: false)) != nil { pending = false }',
            ],
            label='D-12 CollectionEditor.save',
        )

        contacts = (ROOT / 'App/Features/ContactsView.swift').read_text()
        self.assertIn(
            'Button("保存") { let generation = session.generation, target = editing; Task { await save(target: target, expectedGeneration: generation) } }',
            contacts,
        )
        contacts_save = contacts.split('private func save(target: Record?, expectedGeneration: UUID) async {', 1)[1].split('private func remove(', 1)[0]
        self.assertOrdered(
            contacts_save,
            [
                'guard expectedGeneration == session.generation, visible, !busy, target != nil || !uncertain else { return }',
                'if target == nil { try session.markPendingAction("contact-group-create", pending: true); markedPending = true }',
                '} catch {',
                'if target == nil {',
                'if markedPending, let apiError = error as? APIError, apiError.code != "OUTCOME_UNKNOWN" {',
                'if (try? session.markPendingAction("contact-group-create", pending: false)) != nil { uncertain = false }',
                '} else {',
                'uncertain = session.hasPendingAction("contact-group-create")',
            ],
            label='D-12 ContactsView.save',
        )

        # #D-14: RoutedChatView tracks loadedGeneration and preserves ChatView on return
        route_dest = (ROOT / 'App/Components/AppRouteDestination.swift').read_text()
        routed_chat = route_dest.split('private struct RoutedChatView: View {', 1)[1]
        self.assertIn('@State private var loadedGeneration: UUID?', routed_chat)
        self.assertIn(r'.task(id: "\(session.generation.uuidString)|\(userID)") { await load() }', routed_chat)
        self.assertOrdered(
            routed_chat,
            [
                'if peer?.id == userID && loadedGeneration == generation { return }',
                'if peer?.id != userID || loadedGeneration != generation {',
                'peer = nil',
                'loadedGeneration = nil',
                'peer = value',
                'loadedGeneration = generation',
            ],
            label='D-14 RoutedChatView',
        )
        self.assertNotIn('requestID = attempt; error = nil; peer = nil', routed_chat)

        # #B-10: ChatView.load() pre-await flag/ID consumption, defer restoration & !failed guarded re-trigger
        chat_src = (ROOT / 'App/Features/ChatView.swift').read_text()
        chat_load = chat_src.split('private func load(older: Bool = false, reconcileAll: Bool = false) async {', 1)[1].split('private func updateDraft(', 1)[0]
        self.assertIn('defer { loadOwnership.finish(request);', chat_load)
        defer_block = chat_load.split('defer { loadOwnership.finish(request);', 1)[1].split('retryOlder = older; loadError = nil', 1)[0]
        self.assertOrdered(
            defer_block,
            [
                'if !inFlightChangedIDs.isEmpty && session.generation == accountGeneration {',
                'session.changedChatIDs.formUnion(inFlightChangedIDs)',
                'if fullStatePending && session.generation == accountGeneration {',
                'needsFullState = true',
                'if !failed && active && !Task.isCancelled && session.generation == accountGeneration && (needsFullState || !session.changedChatIDs.isEmpty) {',
                'Task { await load() }',
            ],
            label='B-10 ChatView.load defer',
        )
        self.assertEqual(chat_load.count('guard epoch == syncEpoch, !Task.isCancelled else { return }'), 2)
        self.assertOrdered(
            chat_load,
            [
                'let all = needsFullState',
                'if all { needsFullState = false; fullStatePending = true }',
                'for offset in stride(from: 0, to: ids.count, by: 100) {',
                'let consumed = session.changedChatIDs.intersection(batch)',
                'session.changedChatIDs.subtract(consumed)',
                'inFlightChangedIDs = consumed',
                'try await session.call("chat/messages/state"',
                'inFlightChangedIDs = []',
                'fullStatePending = false',
                '} catch {',
                'failed = true',
            ],
            label='B-10 ChatView.load pre-await consume & post-await clear',
        )


if __name__ == '__main__':
    unittest.main()
