"""Static integration scope checks, not runtime subscription or device proof."""
import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

class VisibilityCaptureIntegrationContracts(unittest.TestCase):
    def test_only_two_row_callbacks_change_and_original_app_is_recoverable(self):
        app = (ROOT / 'App/Features/TimelineView.swift').read_text()
        helper = '    private func captureVisibleAfterRowChange() { session.stream.captureNotes(active ? feed.capturedIDsForVisibilityChange(visibleIDs: visibleIDs) : []) }\n'
        self.assertEqual(app.count(helper), 1)
        self.assertEqual(app.count('captureVisibleAfterRowChange()'), 3)
        restored = app.replace(helper, '').replace('visibleIDs.remove(note.id); captureVisibleAfterRowChange()', 'visibleIDs.remove(note.id); captureVisible()').replace('visibleIDs.insert(note.id)\n        captureVisibleAfterRowChange()', 'visibleIDs.insert(note.id)\n        captureVisible()')
        # Reverse only the separately audited C124 Wave 2.2 timeline fixes (#C-09..#C-14).
        c124_pairs = [
            (
                '    private func updateOffset(_ offset: CGFloat) {\n'
                '        if anchor == nil || anchor == "timeline-top" || anchor == "timeline-composer" { atTop = offset > -80 }\n'
                '    }\n'
                '    private func updateAnchor(_ id: String?) {\n'
                '        atTop = id == nil || id == "timeline-top" || id == "timeline-composer"\n'
                '    }\n',
                '    private func updateOffset(_ offset: CGFloat) {\n'
                '        if anchor == nil || anchor == "timeline-top" || anchor == "timeline-panels" { atTop = offset > -80 }\n'
                '    }\n'
                '    private func updateAnchor(_ id: String?) {\n'
                '        atTop = id == nil || id == "timeline-top" || id == "timeline-panels"\n'
                '    }\n',
            ),
            (
                '        if !cached, let priorNewest {\n',
                '        if let priorNewest {\n',
            ),
            (
                '            } while !finished && pages < 20\n'
                '            if !failedOlderRequest { self.error = nil }\n'
                '            if !finished { session.timelineNotice = "离线期间帖子较多，已获取最近内容；可向下继续加载历史。" }\n',
                '            } while !finished && pages < 20\n'
                '            if !finished { session.timelineNotice = "离线期间帖子较多，已获取最近内容；可向下继续加载历史。" }\n',
            ),
            (
                '            let replacingCache = !older && cached\n'
                '            if replacingCache || older || atTop || feed.notes.isEmpty {\n'
                '            #if DEBUG\n'
                '            RefreshDiagnostics.shared.record(.rowsApplied)\n'
                '            #endif\n'
                '                feed.page(result, older: older, preferences: selected, accountID: session.user?.id, replacing: replacingCache)\n'
                '                if replacingCache { visibleIDs.formIntersection(Set(feed.notes.map(\\.id))) }\n'
                '            }\n',
                '            if older || atTop || feed.notes.isEmpty {\n'
                '            #if DEBUG\n'
                '            RefreshDiagnostics.shared.record(.rowsApplied)\n'
                '            #endif\n'
                '                feed.page(result, older: older, preferences: selected, accountID: session.user?.id) }\n',
            ),
            (
                '    var usesWorldResharePolicy = false\n'
                '    var onReplySent: (() -> Void)? = nil\n',
                '    var usesWorldResharePolicy = false\n',
            ),
            (
                '    @State private var error: String?\n'
                '    @State private var feedback: String?\n',
                '    @State private var error: String?\n',
            ),
            (
                '                    if let feedback { Text(feedback).font(.caption).foregroundStyle(PUBOTheme.secondary) }\n'
                '                    if let error { Text(error).font(.caption).foregroundStyle(.red) }\n',
                '                    if let error { Text(error).font(.caption).foregroundStyle(.red) }\n',
            ),
            (
                '            .sheet(isPresented: $reactionPicker, onDismiss: { if pendingReactionConfirmation { pendingReactionConfirmation = false; confirmReaction = true } }) { ReactionPicker { reaction in\n'
                '                let previous = shown["myReaction"].string\n'
                '                proposedReaction = CustomEmoji.sameReaction(previous, reaction) ? nil : reaction\n'
                '                if previous != nil { pendingReactionConfirmation = true } else { Task { await react(reaction) } }\n'
                '            } }\n'
                '            .sheet(isPresented: $replying) { ComposeView(replyTo: shown) { onReplySent?() }.environment(\\.dynamicTypeSize, typeSize) }\n',
                '            .sheet(isPresented: $reactionPicker, onDismiss: { if pendingReactionConfirmation { pendingReactionConfirmation = false; confirmReaction = true } }) { ReactionPicker { reaction in\n'
                '                let previous = shown["myReaction"].string\n'
                '                proposedReaction = previous == reaction ? nil : reaction\n'
                '                if previous != nil { pendingReactionConfirmation = true } else { Task { await react(reaction) } }\n'
                '            } }\n'
                '            .sheet(isPresented: $replying) { ComposeView(replyTo: shown) { }.environment(\\.dynamicTypeSize, typeSize) }\n',
            ),
            (
                '            .confirmationDialog("屏蔽此用户？", isPresented: $confirmBlock) { Button("屏蔽", role: .destructive) { Task { do { _ = try await session.call("blocking/create", ["userId": .string(shown.user.id)], mutation: true); error = nil; feedback = "已屏蔽" } catch { feedback = nil; self.error = error.localizedDescription } } } }\n',
                '            .confirmationDialog("屏蔽此用户？", isPresented: $confirmBlock) { Button("屏蔽", role: .destructive) { Task { do { _ = try await session.call("blocking/create", ["userId": .string(shown.user.id)], mutation: true); error = "已屏蔽" } catch { self.error = error.localizedDescription } } } }\n',
            ),
            (
                '    private func chooseReaction(_ reaction: String) {\n'
                '        let previous = shown["myReaction"].string\n'
                '        if previous != nil {\n'
                '            proposedReaction = CustomEmoji.sameReaction(previous, reaction) ? nil : reaction\n'
                '            confirmReaction = true\n'
                '        } else { Task { await react(reaction) } }\n'
                '    }\n'
                '    private func favorite(_ wanted: Bool) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        do {\n'
                '            let state = try await session.call("notes/state", ["noteId": .string(shown.id)])\n'
                '            if state["isFavorited"].bool != wanted { _ = try await session.call(wanted ? "notes/favorites/create" : "notes/favorites/delete", ["noteId": .string(shown.id)], mutation: true) }\n'
                '            error = nil; feedback = wanted ? "已收藏" : "已取消收藏"\n'
                '        } catch { feedback = nil; self.error = error.localizedDescription }\n'
                '    }\n'
                '    private func pin(_ id: String) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        let wanted = !(session.user?["pinnedNoteIds"].array.compactMap(\\.string) ?? []).contains(id)\n'
                '        do {\n'
                '            do { _ = try await session.call(wanted ? "i/pin" : "i/unpin", ["noteId": .string(id)], mutation: true) }\n'
                '            catch { if (error as? APIError)?.code != "OUTCOME_UNKNOWN" { throw error } }\n'
                '            try await session.refreshUser()\n'
                '            guard (session.user?["pinnedNoteIds"].array.compactMap(\\.string) ?? []).contains(id) == wanted else { throw APIError.uncertain }\n'
                '            error = nil; feedback = wanted ? "已置顶到个人主页" : "已取消置顶"\n'
                '        } catch { feedback = nil; self.error = error.localizedDescription }\n'
                '    }\n'
                '    private func deleteNote() async {\n'
                '        guard !busy, let id = ownDeleteID else { return }; busy = true; defer { busy = false }\n'
                '        do { _ = try await session.call("notes/delete", ["noteId": .string(id)], mutation: true); session.deletedNoteIDs.insert(id) }\n'
                '        catch {\n'
                '            if (error as? APIError)?.code == "OUTCOME_UNKNOWN" {\n'
                '                do { _ = try await session.call("notes/show", ["noteId": .string(id)]); feedback = nil; self.error = APIError.uncertain.message }\n'
                '                catch { if (error as? APIError)?.code == "NO_SUCH_NOTE" { session.deletedNoteIDs.insert(id) } else { feedback = nil; self.error = error.localizedDescription } }\n'
                '            } else { feedback = nil; self.error = error.localizedDescription }\n'
                '        }\n'
                '    }\n'
                '    private func react(_ value: String?) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        let id = shown.id\n'
                '        do {\n'
                '            let before = try await session.call("notes/show", ["noteId": .string(id)])\n'
                '            let previous = before["myReaction"].string\n'
                '            if !CustomEmoji.sameReaction(previous, value) {\n'
                '                if previous != nil { _ = try await session.call("notes/reactions/delete", ["noteId": .string(id)], mutation: true) }\n'
                '                if let value { _ = try await session.call("notes/reactions/create", ["noteId": .string(id), "reaction": .string(CustomEmoji.normalizedReaction(value))], mutation: true) }\n'
                '            }\n'
                '            current = Record(try await session.call("notes/show", ["noteId": .string(id)])); error = nil\n'
                '            if value != nil && !reduceMotion {\n'
                '                withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { reactionPulse = true }\n'
                '                try? await Task.sleep(for: .milliseconds(180)); withAnimation(.easeOut(duration: 0.2)) { reactionPulse = false }\n'
                '            }\n'
                '        } catch {\n'
                '            let failure = error\n'
                '            if let verified = try? await session.call("notes/show", ["noteId": .string(id)]) {\n'
                '                current = Record(verified)\n'
                '                if CustomEmoji.sameReaction(verified["myReaction"].string, value) {\n'
                '                    self.error = nil\n'
                '                } else {\n'
                '                    feedback = nil\n'
                '                    self.error = "反应未完成，已核对当前状态，请重试。"\n'
                '                }\n'
                '            } else { feedback = nil; self.error = failure.localizedDescription }\n'
                '        }\n'
                '    }\n'
                '    private func renote() async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        let privacy = ComposePrivacy.resolve(\n'
                '            visibility: shown["visibility"].string ?? "public",\n'
                '            localOnly: shown["localOnly"].bool,\n'
                '            recipientIDs: [],\n'
                '            reply: shown,\n'
                '            channelID: nil,\n'
                '            accountID: session.user?.id ?? "",\n'
                '            seedReplyRecipients: true,\n'
                '            silenced: session.user?["isSilenced"].bool ?? false\n'
                '        )\n'
                '        var body: [String: JSONValue] = [\n'
                '            "renoteId": .string(shown.id),\n'
                '            "visibility": .string(privacy.visibility),\n'
                '            "localOnly": .bool(privacy.localOnly),\n'
                '        ]\n'
                '        if privacy.visibility == "specified" { body["visibleUserIds"] = .strings(privacy.recipientIDs) }\n'
                '        do { _ = try await session.call("notes/create", body, mutation: true); error = nil; feedback = "已转发" }\n'
                '        catch { feedback = nil; self.error = error.localizedDescription }\n'
                '    }\n',
                '    private func chooseReaction(_ reaction: String) {\n'
                '        let previous = shown["myReaction"].string\n'
                '        if previous != nil {\n'
                '            proposedReaction = previous == reaction ? nil : reaction\n'
                '            confirmReaction = true\n'
                '        } else { Task { await react(reaction) } }\n'
                '    }\n'
                '    private func favorite(_ wanted: Bool) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        do {\n'
                '            let state = try await session.call("notes/state", ["noteId": .string(shown.id)])\n'
                '            if state["isFavorited"].bool != wanted { _ = try await session.call(wanted ? "notes/favorites/create" : "notes/favorites/delete", ["noteId": .string(shown.id)], mutation: true) }\n'
                '            error = wanted ? "已收藏" : "已取消收藏"\n'
                '        } catch { self.error = error.localizedDescription }\n'
                '    }\n'
                '    private func pin(_ id: String) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        let wanted = !(session.user?["pinnedNoteIds"].array.compactMap(\\.string) ?? []).contains(id)\n'
                '        do {\n'
                '            do { _ = try await session.call(wanted ? "i/pin" : "i/unpin", ["noteId": .string(id)], mutation: true) }\n'
                '            catch { if (error as? APIError)?.code != "OUTCOME_UNKNOWN" { throw error } }\n'
                '            try await session.refreshUser()\n'
                '            guard (session.user?["pinnedNoteIds"].array.compactMap(\\.string) ?? []).contains(id) == wanted else { throw APIError.uncertain }\n'
                '            error = wanted ? "已置顶到个人主页" : "已取消置顶"\n'
                '        } catch { self.error = error.localizedDescription }\n'
                '    }\n'
                '    private func deleteNote() async {\n'
                '        guard !busy, let id = ownDeleteID else { return }; busy = true; defer { busy = false }\n'
                '        do { _ = try await session.call("notes/delete", ["noteId": .string(id)], mutation: true); session.deletedNoteIDs.insert(id) }\n'
                '        catch {\n'
                '            if (error as? APIError)?.code == "OUTCOME_UNKNOWN" {\n'
                '                do { _ = try await session.call("notes/show", ["noteId": .string(id)]); self.error = APIError.uncertain.message }\n'
                '                catch { if (error as? APIError)?.code == "NO_SUCH_NOTE" { session.deletedNoteIDs.insert(id) } else { self.error = error.localizedDescription } }\n'
                '            } else { self.error = error.localizedDescription }\n'
                '        }\n'
                '    }\n'
                '    private func react(_ value: String?) async {\n'
                '        guard !busy else { return }; busy = true; defer { busy = false }\n'
                '        let id = shown.id\n'
                '        do {\n'
                '            let before = try await session.call("notes/show", ["noteId": .string(id)])\n'
                '            let previous = before["myReaction"].string\n'
                '            if previous != value {\n'
                '                if previous != nil { _ = try await session.call("notes/reactions/delete", ["noteId": .string(id)], mutation: true) }\n'
                '                if let value { _ = try await session.call("notes/reactions/create", ["noteId": .string(id), "reaction": .string(value)], mutation: true) }\n'
                '            }\n'
                '            current = Record(try await session.call("notes/show", ["noteId": .string(id)])); error = nil\n'
                '            if value != nil && !reduceMotion {\n'
                '                withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { reactionPulse = true }\n'
                '                try? await Task.sleep(for: .milliseconds(180)); withAnimation(.easeOut(duration: 0.2)) { reactionPulse = false }\n'
                '            }\n'
                '        } catch {\n'
                '            let failure = error\n'
                '            if let verified = try? await session.call("notes/show", ["noteId": .string(id)]) {\n'
                '                current = Record(verified)\n'
                '                self.error = verified["myReaction"].string == value ? nil : "反应未完成，已核对当前状态，请重试。"\n'
                '            } else { self.error = failure.localizedDescription }\n'
                '        }\n'
                '    }\n'
                '    private func renote() async {\n'
                '        busy = true; defer { busy = false }\n'
                '        do { _ = try await session.call("notes/create", ["renoteId": .string(shown.id)], mutation: true); error = "已转发" }\n'
                '        catch { self.error = error.localizedDescription }\n'
                '    }\n',
            ),
            (
                '    @State private var busy = false\n'
                '    @State private var failedOlder = false\n'
                '    @State private var needsRefresh = false\n'
                '    var body: some View {\n'
                '        List {\n'
                '            if let note { NoteCard(note: note, detail: true, onReplySent: { Task { await load() } }) }\n'
                '            else if busy { ProgressView("正在加载帖子…") }\n'
                '            if !busy, let error { ErrorBanner(message: error) { Task { await load(older: failedOlder) } } }\n'
                '            Section("回复") {\n'
                '                ForEach(replyPage.rows) { NoteCard(note: $0, onReplySent: { Task { await load() } }) }\n',
                '    @State private var busy = false\n'
                '    @State private var failedOlder = false\n'
                '    var body: some View {\n'
                '        List {\n'
                '            if let note { NoteCard(note: note, detail: true) }\n'
                '            else if busy { ProgressView("正在加载帖子…") }\n'
                '            if !busy, let error { ErrorBanner(message: error) { Task { await load(older: failedOlder) } } }\n'
                '            Section("回复") {\n'
                '                ForEach(replyPage.rows) { NoteCard(note: $0) }\n',
            ),
            (
                '    private func load(older: Bool = false) async {\n'
                '        guard !busy else {\n'
                '            if !older { needsRefresh = true }\n'
                '            return\n'
                '        }\n'
                '        let cursor = older ? replyPage.olderCursor : nil\n'
                '        guard !older || cursor != nil else { return }\n'
                '        let epoch = session.generation\n'
                '        busy = true\n'
                '        if !older { needsRefresh = false }\n'
                '        defer {\n'
                '            busy = false\n'
                '            if needsRefresh {\n'
                '                needsRefresh = false\n'
                '                if !Task.isCancelled && epoch == session.generation {\n'
                '                    Task { await load() }\n'
                '                }\n'
                '            }\n'
                '        }\n'
                '        do {\n'
                '            if !older {\n'
                '                let loaded = Record(try await session.call("notes/show", ["noteId": .string(noteID)]))\n'
                '                try Task.checkCancellation()\n'
                '                guard epoch == session.generation else { return }\n'
                '                guard loaded.id == noteID else { throw APIError.invalidResponse }\n'
                '                note = loaded\n'
                '            }\n'
                '            var fields: [String: JSONValue] = ["noteId": .string(noteID), "limit": .number(Double(NoteDetailReplyPage.limit))]\n'
                '            if let cursor { fields["untilId"] = .string(cursor) }\n'
                '            let result = try await session.call("notes/replies", fields)\n'
                '            try Task.checkCancellation()\n'
                '            guard epoch == session.generation else { return }\n'
                '            try replyPage.apply(result, older: older)\n'
                '            failedOlder = false; error = nil\n'
                '        } catch is CancellationError {\n'
                '        } catch {\n'
                '            guard !Task.isCancelled, epoch == session.generation else { return }\n'
                '            failedOlder = older; self.error = error.localizedDescription\n'
                '        }\n',
                '    private func load(older: Bool = false) async {\n'
                '        guard !busy else { return }\n'
                '        let cursor = older ? replyPage.olderCursor : nil\n'
                '        guard !older || cursor != nil else { return }\n'
                '        busy = true; defer { busy = false }\n'
                '        do {\n'
                '            if !older { note = Record(try await session.call("notes/show", ["noteId": .string(noteID)])) }\n'
                '            var fields: [String: JSONValue] = ["noteId": .string(noteID), "limit": .number(Double(NoteDetailReplyPage.limit))]\n'
                '            if let cursor { fields["untilId"] = .string(cursor) }\n'
                '            let result = try await session.call("notes/replies", fields)\n'
                '            try replyPage.apply(result, older: older)\n'
                '            failedOlder = false; error = nil\n'
                '        } catch { failedOlder = older; self.error = error.localizedDescription }\n',
            ),
        ]
        for current_snippet, prior_snippet in c124_pairs:
            self.assertEqual(restored.count(current_snippet), 1)
            restored = restored.replace(current_snippet, prior_snippet, 1)
        # Reverse only the separately audited C101 initial-retry presentation and home.more Menu compositing boundary.
        # The unchanged full-file digest rejects all unrelated drift.
        retry_presentation = '                        if loading && requestContext == context && feed.notes.isEmpty && error != nil && !failedOlderRequest {\n                            ProgressView("正在加载帖子…")\n                                .frame(maxWidth: .infinity).padding(24)\n                                .accessibilityIdentifier("timeline.initialRetryLoading")\n                        } else {\n                            if let error, !failedOlderRequest { ErrorBanner(message: error) { Task { await load() } }.padding(12).accessibilityIdentifier("timeline.refreshRetry") }\n                            if feed.notes.isEmpty && !firstLoadFinished && error == nil { ForEach(0..<3) { _ in PostLoadingSkeleton().padding(12) } }\n                        }\n'
        prior_presentation = '                        if let error, !failedOlderRequest { ErrorBanner(message: error) { Task { await load() } }.padding(12).accessibilityIdentifier("timeline.refreshRetry") }\n                        if feed.notes.isEmpty && !firstLoadFinished && error == nil { ForEach(0..<3) { _ in PostLoadingSkeleton().padding(12) } }\n'
        self.assertEqual(restored.count(retry_presentation), 1)
        restored = restored.replace(retry_presentation, prior_presentation, 1)
        more_menu_boundary = '            } label: { FeedIcon(name: "dots").frame(width: 44, height: 44).contentShape(Rectangle()) }\n                .compositingGroup()\n                .accessibilityLabel("世界圈筛选").accessibilityIdentifier("home.more")\n'
        prior_more_menu = '            } label: { FeedIcon(name: "dots").frame(width: 44, height: 44).contentShape(Rectangle()) }\n                .accessibilityLabel("世界圈筛选").accessibilityIdentifier("home.more")\n'
        self.assertEqual(restored.count(more_menu_boundary), 1)
        restored = restored.replace(more_menu_boundary, prior_more_menu, 1)
        # Reverse only the separately audited C104 older-retry banner hide, NoteCard Menu compositing boundaries, and NoteDetailView retry state.
        c104_pairs = [
            (
                '            if !loading, let error, failedOlderRequest {\n',
                '            if let error, failedOlderRequest {\n',
            ),
            (
                '                    .compositingGroup()\n                    .accessibilityLabel("转发或引用").accessibilityIdentifier("note.renote." + rowID)\n',
                '                    .accessibilityLabel("转发或引用").accessibilityIdentifier("note.renote." + rowID)\n',
            ),
            (
                '                } label: { NoteIcon(system: "ellipsis", web: "dots", appearance: appearance, size: actionSize).frame(width: 44, height: 44).feedHitShape(appearance) }.compositingGroup().accessibilityLabel("帖子更多操作").accessibilityIdentifier("note.more." + rowID)\n',
                '                } label: { NoteIcon(system: "ellipsis", web: "dots", appearance: appearance, size: actionSize).frame(width: 44, height: 44).feedHitShape(appearance) }.accessibilityLabel("帖子更多操作").accessibilityIdentifier("note.more." + rowID)\n',
            ),
            (
                '    @State private var busy = false\n    @State private var failedOlder = false\n    var body: some View {\n        List {\n            if let note { NoteCard(note: note, detail: true) }\n            else if busy { ProgressView("正在加载帖子…") }\n            if !busy, let error { ErrorBanner(message: error) { Task { await load(older: failedOlder) } } }\n',
                '    @State private var busy = false\n    var body: some View {\n        List {\n            if let note { NoteCard(note: note, detail: true) }\n            if let error { ErrorBanner(message: error) { Task { await load() } } }\n',
            ),
            (
                '            failedOlder = false; error = nil\n        } catch { failedOlder = older; self.error = error.localizedDescription }\n',
                '            error = nil\n        } catch { self.error = error.localizedDescription }\n',
            ),
        ]
        for current_snippet, prior_snippet in c104_pairs:
            self.assertEqual(restored.count(current_snippet), 1)
            restored = restored.replace(current_snippet, prior_snippet, 1)
        # Reverse only the separately audited C105 dark-mode compose button accent softening.
        c105_compose = '                        .foregroundStyle(PUBOTheme.adaptive(0x192320, 0x101814)).background(PUBOTheme.adaptive(0x86b300, 0x7ca620), in: RoundedRectangle(cornerRadius: 12))\n'
        prior_compose = '                        .foregroundStyle(Color(red: 25/255, green: 35/255, blue: 32/255)).background(PUBOTheme.accent, in: RoundedRectangle(cornerRadius: 12))\n'
        self.assertEqual(restored.count(c105_compose), 1)
        restored = restored.replace(c105_compose, prior_compose, 1)
        data = restored.encode()
        self.assertEqual(hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest(), '3255655f356a6da11e8b3202a8a5df398d8f97fa')

    def test_policy_conservative_and_original_filter_retained(self):
        core = (ROOT / 'Sources/PUBOCore/TimelineState.swift').read_text()
        policy = core.split('public enum VisibilityCapturePath', 1)[1].split('private func cleaned', 1)[0]
        self.assertIn('notes.count >= 200 && (1...8).contains(visibleCount)', policy)
        self.assertIn('case .binary: return experimentalCapturedIDs(visibleIDs: visibleIDs)', policy)
        self.assertIn('case .filter: return TimelinePresentation.capturedIDs(notes.filter { visibleIDs.contains($0.id) })', policy)
        for forbidden in ['Task', 'async', 'await', 'Dictionary', 'cache', 'sleep']:
            self.assertNotIn(forbidden, policy)

    def test_native_differential_oracle_covers_policy_and_boundaries(self):
        source = (ROOT / 'Tests/PUBOCoreTests/TimelineCaptureLookupTests.swift').read_text()
        self.assertIn('XCTAssertEqual(state.capturedIDsForVisibilityChange(visibleIDs: visible), oracle', source)
        self.assertIn('[0, 20, 199, 200, 201, 2000]', source)
        self.assertIn('[0, 1, 8, 9, 2001]', source)
        self.assertIn('testSparsePolicyStillReadsReplacedRecordsAndExcludesRemovedIDs', source)
        self.assertIn('for step in 0..<400', source)
