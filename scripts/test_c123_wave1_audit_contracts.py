"""Static source contracts for C123 Wave 1 full-codebase audit fixes (3 P0 + 17 high-priority P1). Not a substitute for Simulator UI tests or physical-device checks."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Wave1AuditContracts(unittest.TestCase):
    def test_p0_fixes_cursor_poll_and_avatar_decorations(self):
        cursor = (ROOT / 'App/Components/CursorTextEditor.swift').read_text()
        for required in [
            'for window in windowScene.windows.reversed() where !window.isHidden',
            'for subview in view.subviews.reversed()',
            'textView.isFirstResponder',
            'var rejectsInput = false',
            'let target = enabled ? focused.wrappedValue : false',
            'func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool',
            '!parent.rejectsInput',
        ]:
            self.assertIn(required, cursor)

        social = (ROOT / 'App/Features/SocialViews.swift').read_text()
        poll_editor = social.split('struct PollEditor: View', 1)[1]
        self.assertIn('draft.choices.indices.contains(index) ? draft.choices[index] : ""', poll_editor)
        self.assertIn('if draft.choices.indices.contains(index) { draft.choices.remove(at: index) }', poll_editor)
        self.assertNotIn('$draft.choices[index]', poll_editor)

        decorations = (ROOT / 'App/Features/AvatarDecorationsView.swift').read_text()
        self.assertIn('guard selected.indices.contains(index) else { return }', decorations)
        self.assertIn('selected.remove(at: index)', decorations)
        self.assertIn('}.buttonStyle(.borderless)', decorations)

    def test_push_auth_web_scopes_and_stream_safety(self):
        session = (ROOT / 'App/Infrastructure/AppSession.swift').read_text()
        self.assertIn('func retryStart() async', session)
        self.assertIn('let switchingExistingUser = user != nil', session)
        self.assertIn('if switchingExistingUser {', session)
        self.assertIn('stream.clearContext()', session)

        push = (ROOT / 'App/Infrastructure/NativePushController.swift').read_text()
        self.assertIn('if let session, !session.testMode, (session.user != nil || session.token != nil)', push)
        self.assertIn('if let roomID = message["toRoomId"].string, !roomID.isEmpty', push)
        self.assertIn('session.open(.room(room.id), owner: notice.accountID, generation: generation)', push)

        web = (ROOT / 'App/Infrastructure/WebAuthorization.swift').read_text()
        self.assertIn('"read:clip-favorite"', web)
        self.assertIn('"write:clip-favorite"', web)
        self.assertIn('func login(api: APIClient, ephemeral: Bool = false)', web)
        self.assertIn('session?.prefersEphemeralWebBrowserSession = ephemeral', web)

        app = (ROOT / 'App/PUBOApp.swift').read_text()
        self.assertIn('else if phase == .background { session.stream.stop(); session.admin.clear(); session.security.clear() }', app)

        admin_auth = (ROOT / 'App/Infrastructure/AdminAuthorization.swift').read_text()
        self.assertIn('if phase == .background { password = ""; otp = "" }', admin_auth)
        self.assertIn('func clear(notice: String? = nil)', admin_auth)

        security = (ROOT / 'App/Features/AccountSecurityView.swift').read_text()
        self.assertIn('if phase == .background { clear() }', security)
        self.assertIn('private var normalizedSetupCode: String { setupCode.filter(\\.isNumber) }', security)
        self.assertIn('UIPasteboard.general.string = backupCodes.joined(separator: "\\n")', security)
        self.assertIn('DisclosureGroup("已在验证器保存密钥？输入 6 位验证码完成绑定"', security)

        auth_view = (ROOT / 'App/Features/AuthView.swift').read_text()
        self.assertIn('.accessibilityIdentifier("auth.restoreRetry")', auth_view)
        self.assertIn('if !addingAccount {', auth_view)
        self.assertIn('if addingAccount { dismiss() }', auth_view)

        auth_flow = (ROOT / 'App/Features/AuthFlow.swift').read_text()
        self.assertIn('web.login(api: session.api, ephemeral: addingAccount)', auth_flow)
        self.assertIn('onAuthenticated?()', auth_flow)

        stream = (ROOT / 'App/Infrastructure/StreamClient.swift').read_text()
        for required in [
            'func clearContext()',
            'func hideChat(_ id: String)',
            'func hideRoom(_ id: String)',
            'let initialTimelineID = self.timelineChannelID',
            'guard self.timelineChannelID == initialTimelineID, self.peerID == nil, self.roomID == nil, self.socket === socket else { continue }',
        ]:
            self.assertIn(required, stream)

    def test_chat_room_voice_attachment_scanner_profile_and_verification_fixes(self):
        chat = (ROOT / 'App/Features/ChatView.swift').read_text()
        for required in [
            'session.stream.hideChat(peer.id)',
            '.disabled(busy || (!recorder.recording && attachments.count >= 10))',
            'if phase == .background {',
            'else if mime.hasPrefix("image/") {',
            'PrivateImageDecoder.decode(content, maxPixel: 2048)',
            'previewImage: previewImage',
        ]:
            self.assertIn(required, chat)

        room = (ROOT / 'App/Features/RoomChatView.swift').read_text()
        for required in [
            'if draft.pending && !busy {',
            'rejectsInput: busy',
            'pendingContextJump = true',
            'if pendingContextJump { pendingContextJump = false }',
            'let startedInContextMode = contextMode',
            'guard startedInContextMode || !contextMode else { return }',
            'session.stream.hideRoom(roomID)',
        ]:
            self.assertIn(required, room)

        voice = (ROOT / 'App/Infrastructure/VoiceRecorder.swift').read_text()
        for required in [
            'guard !recording, !starting else { return }',
            'guard attempt == currentAttempt, !Task.isCancelled else { throw CancellationError() }',
            'AVAudioSession.interruptionNotification',
            'audioRecorderEncodeErrorDidOccur',
        ]:
            self.assertIn(required, voice)

        actions = (ROOT / 'App/Features/ChatMessageActions.swift').read_text()
        self.assertIn('self.draft?.uncertain = false; saveDraft(); error = nil', actions)

        inline = (ROOT / 'App/Components/ChatInteractionComponents.swift').read_text()
        self.assertIn('.onChange(of: mediaActive) { _, isMediaActive in if !isMediaActive { stopPlayback() } }', inline)
        self.assertIn('Button("查看与保存语音") { stopPlayback(); open() }', inline)

        scanner = (ROOT / 'App/Features/FriendQRScannerView.swift').read_text()
        self.assertIn('if authorized && visible && phase == .active && !accepted && !showMyQR {', scanner)
        self.assertIn('.onChange(of: showMyQR) { _, _ in captureEpoch = UUID() }', scanner)
        self.assertIn('guard visible, phase == .active, !showMyQR, epoch == captureEpoch', scanner)

        profile = (ROOT / 'App/Features/ProfileView.swift').read_text()
        self.assertIn('.task(id: context) { await loadForContext() }', profile)
        self.assertIn('Records.merge(notes, result, limit: 10_000)', profile)
        self.assertIn('Button("移除此项", role: .destructive) { profileFields.removeAll { $0.id == field.id } }.buttonStyle(.borderless)', profile)

        verification = (ROOT / 'App/Features/VerificationApplicationView.swift').read_text()
        self.assertIn('private func clearSensitive(cancelTask: Bool = true)', verification)
        self.assertIn('clearSensitive(cancelTask: false); application = result; loaded = true; error = "已撤回"; try await session.refreshUser()', verification)


if __name__ == '__main__':
    unittest.main()
