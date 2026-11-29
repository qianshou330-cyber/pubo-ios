import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import PUBOCore

struct ProfileView: View {
    @Environment(AppSession.self) private var session
    let userID: String
    @State private var user: Record?
    @State private var notes: [Record] = []
    @State private var error: String?
    @State private var reporting = false
    @State private var editing = false
    @State private var busy = false
    @State private var loadingProfile = false
    @State private var hasMore = true
    @State private var followConfirmation: ProfileFollowAction?
    @State private var followNeedsRefresh = false
    @State private var showMyQR = false
    @State private var scannedUserID: String?
    @State private var showScannedProfile = false
    @State private var loadedContext: String?
    @State private var profileRequestID = UUID()
    @State private var notesRequestID = UUID()
    private var context: String { "\(session.generation.uuidString)|\(userID)" }
    private var own: Bool { session.user?.id == userID }
    var body: some View {
        List {
            if let user {
                Section {
                    if let url = safeMediaURL(user["bannerUrl"].string) { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { PUBOTheme.button }.frame(height: 150).clipped().accessibilityLabel("个人主页背景图") }
                    HStack {
                        Avatar(user: user, size: 64)
                        VStack(alignment: .leading) {
                            Text(user.displayName).font(.title2.bold())
                            if let handle = FolloweeDisplayHandle.text(for: user) {
                                Text(verbatim: handle).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !Record.list(user["badgeRoles"]).isEmpty { RoleBadges(user: user) }
                    if let description = user["description"].string { NoteText(text: description) }
                    if let location = user["location"].string, !location.isEmpty { Label(location, systemImage: "mappin.and.ellipse").accessibilityLabel("所在地：" + location) }
                    if let birthday = user["birthday"].string, !birthday.isEmpty { Label("生日：" + birthday, systemImage: "gift").accessibilityIdentifier("profile.birthday") }
                    if let date = puboDate(user["createdAt"].string) { Label("注册于 " + date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar") }
                    Text("帖子 \(user["notesCount"].int)").font(.callout).foregroundStyle(.secondary)
                    ForEach(Array(user["fields"].array.enumerated()), id: \.offset) { _, field in
                        VStack(alignment: .leading) {
                            Text(field["name"].string ?? "").font(.caption.bold())
                            NoteText(text: field["value"].string ?? "")
                            if ProfilePresentation.verified(field["value"].string ?? "", links: user["verifiedLinks"]) {
                                Label("已验证链接", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(PUBOTheme.accent)
                            }
                        }
                    }
                    HStack {
                        NavigationLink("关注 \(user["followingCount"].int)") { FollowListView(userID: userID, followers: false) }
                        Spacer()
                        NavigationLink("关注者 \(user["followersCount"].int)") { FollowListView(userID: userID, followers: true) }
                    }.font(.callout)
                    if own { Button("编辑个人资料") { editing = true } }
                    else if session.user != nil {
                        let action = ProfileFollowAction(user: user)
                        Button(action.title) {
                            if action.requiresConfirmation { followConfirmation = action }
                            else { Task { await follow(action) } }
                        }.disabled(busy || followNeedsRefresh).accessibilityIdentifier("profile.follow")
                        if user["hasPendingFollowRequestFromYou"].bool && !user["isFollowing"].bool {
                            Text(user["isLocked"].bool ? "关注申请待对方批准" : "关注请求处理中").font(.caption).foregroundStyle(.secondary)
                        }
                        if followNeedsRefresh { Text("请先刷新个人资料，核对关注状态后再操作。").font(.caption).foregroundStyle(.secondary) }
                        if user["host"].isNull { NavigationLink("发送私信") { ChatView(peer: user) } }
                        Menu("更多操作") {
                            Button("举报") { reporting = true }
                            Button(user["isBlocking"].bool ? "解除屏蔽" : "屏蔽此用户", role: .destructive) { Task { await block(user) } }
                        }.compositingGroup()
                    }
                }.listRowBackground(PUBOTheme.panel)
            }
            if !busy && !loadingProfile, let error { ErrorBanner(message: error) { Task { await load() } } }
            if let user, !user["pinnedNotes"].array.isEmpty { Section("置顶帖子") { ForEach(Record.list(user["pinnedNotes"])) { NoteCard(note: $0) } }.listRowBackground(PUBOTheme.panel) }
            Section("帖子") { ForEach(notes) { NoteCard(note: $0) }; if hasMore && !notes.isEmpty { Button("加载更多") { Task { await loadNotes(older: true) } }.disabled(busy) } }.listRowBackground(PUBOTheme.panel)
        }.puboForm().navigationTitle(own ? "我的主页" : "个人主页").task(id: context) { await loadForContext() }.refreshable { await load() }
            .toolbar {
                if own {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { scannedUserID = nil; showMyQR = true } label: {
                            Image(systemName: "qrcode").frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("profile.qrcode")
                        .accessibilityLabel("我的二维码")
                    }
                }
            }
            .sheet(isPresented: $reporting) { ReportView(userID: userID) }
            .sheet(isPresented: $editing) { EditProfileView { Task { await load() } } }
            .sheet(isPresented: $showMyQR, onDismiss: { showScannedProfile = scannedUserID != nil }) {
                NavigationStack {
                    MyQRCodeView { id in scannedUserID = id }
                }
            }
            .navigationDestination(isPresented: $showScannedProfile) {
                if let scannedUserID { ProfileView(userID: scannedUserID) }
            }
            .alert(followConfirmation == .unfollow ? "确认取消关注此用户？" : "确认撤回关注申请？", isPresented: Binding(get: { followConfirmation != nil }, set: { if !$0 { followConfirmation = nil } })) {
                if let action = followConfirmation { Button(action.title, role: .destructive) { Task { await follow(action) } }.accessibilityIdentifier("profile.confirmFollow") }
                Button("保留", role: .cancel) { followConfirmation = nil }.accessibilityIdentifier("profile.keepFollow")
            }
    }
    private func loadForContext() async {
        let current = context
        guard loadedContext != current else { return }
        profileRequestID = UUID()
        notesRequestID = UUID()
        user = nil; notes = []; error = nil; hasMore = true; followNeedsRefresh = false
        loadingProfile = false; busy = false
        await load()
    }
    private func load() async {
        guard !loadingProfile else { return }
        let current = context, attempt = UUID()
        profileRequestID = attempt
        loadingProfile = true
        defer { if profileRequestID == attempt { loadingProfile = false } }
        do {
            let fresh = Record(try await session.call("users/show", ["userId": .string(userID)]))
            try Task.checkCancellation()
            guard profileRequestID == attempt, context == current else { return }
            user = fresh; loadedContext = current; followNeedsRefresh = false; error = nil
            if profileRequestID == attempt { loadingProfile = false }
            await loadNotes(force: true)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled && profileRequestID == attempt && context == current {
                self.error = error.localizedDescription
            }
        }
    }
    private func loadNotes(older: Bool = false, force: Bool = false) async {
        guard force || !busy else { return }
        let current = context, attempt = UUID()
        notesRequestID = attempt
        busy = true
        defer { if notesRequestID == attempt { busy = false } }
        do {
            var fields: [String: JSONValue] = ["userId": .string(userID), "limit": .number(20)]
            let previousLastID = older ? notes.last?.id : nil
            if let previousLastID { fields["untilId"] = .string(previousLastID) }
            let result = Record.list(try await session.call("users/notes", fields))
            try Task.checkCancellation()
            guard notesRequestID == attempt, context == current else { return }
            let merged = older ? Records.merge(notes, result, limit: 10_000) : result
            notes = merged
            let advanced = !older || merged.last?.id != previousLastID
            hasMore = result.count == 20 && advanced
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled && notesRequestID == attempt && context == current {
                self.error = error.localizedDescription
            }
        }
    }
    private func follow(_ action: ProfileFollowAction) async {
        guard !busy, !followNeedsRefresh else { return }
        busy = true; defer { busy = false; followConfirmation = nil }
        do {
            let current = Record(try await session.call("users/show", ["userId": .string(userID)]))
            self.user = current
            guard ProfileFollowAction(user: current) == action else {
                error = "关注状态已变化，请核对后重新选择。"; return
            }
            // Require a fresh read before any retry, even if the mutation response is lost.
            followNeedsRefresh = true
            _ = try await session.call(action.endpoint, ["userId": .string(userID)], mutation: true)
            self.user = Record(try await session.call("users/show", ["userId": .string(userID)]))
            followNeedsRefresh = false; error = nil
        } catch {
            let failure = error
            if let checked = try? await session.call("users/show", ["userId": .string(userID)]) {
                self.user = Record(checked); followNeedsRefresh = false
            }
            self.error = failure.localizedDescription
        }
    }
    private func block(_ user: Record) async {
        do { _ = try await session.call(user["isBlocking"].bool ? "blocking/delete" : "blocking/create", ["userId": .string(userID)], mutation: true); await load() }
        catch { self.error = error.localizedDescription }
    }
}

struct FollowListView: View {
    @Environment(AppSession.self) private var session
    let userID: String
    let followers: Bool
    @State private var page = FollowListPage()
    @State private var error: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var failedReset = true
    @State private var visible = true
    @State private var requestID = UUID()
    private var context: String { session.generation.uuidString + "|" + userID + "|" + String(followers) }
    var body: some View {
        List {
            ForEach(page.rows) { row in
                let user = Record(row[followers ? "follower" : "followee"])
                NavigationLink { ProfileView(userID: user.id) } label: {
                    HStack {
                        Avatar(user: user)
                        VStack(alignment: .leading) {
                            Text(user.displayName)
                            if let handle = FolloweeDisplayHandle.text(for: user) {
                                Text(verbatim: handle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if busy { ProgressView().accessibilityIdentifier("followList.loading") }
            if loaded && !busy && page.rows.isEmpty && !page.hasMore && error == nil { Text(followers ? "暂无关注者" : "暂无关注").accessibilityIdentifier("followList.empty") }
            if !busy, let error { ErrorBanner(message: error, retryIdentifier: "followList.retry") { Task { await load(reset: failedReset, fromRetry: true) } } }
            if loaded && page.hasMore { Button("加载更多") { Task { await load() } }.disabled(busy).accessibilityIdentifier("followList.more") }
        }.puboList().navigationTitle(followers ? "关注者" : "关注")
            .onAppear { visible = true }
            .onDisappear { visible = false; requestID = UUID(); busy = false }
            .task(id: context) { page = FollowListPage(); loaded = false; error = nil; await load(reset: true) }
            .refreshable { await load(reset: true) }
    }
    private func load(reset: Bool = false, fromRetry: Bool = false) async {
        guard visible, !userID.isEmpty, (!fromRetry || !busy), reset || (!busy && page.hasMore) else { return }
        let attempt = UUID(), source = context
        requestID = attempt; busy = true
        defer { if requestID == attempt { busy = false } }
        do {
            var fields: [String: JSONValue] = ["userId": .string(userID), "limit": .number(30)]
            if !reset, let cursor = page.cursor { fields["untilId"] = .string(cursor) }
            let result = try await session.call(followers ? "users/followers" : "users/following", fields)
            try Task.checkCancellation()
            guard visible, requestID == attempt, source == context else { return }
            try page.apply(result, reset: reset, followers: followers, limit: 30)
            loaded = true; error = nil
        } catch {
            if !Task.isCancelled && visible && requestID == attempt && source == context { failedReset = reset; self.error = error.localizedDescription }
        }
    }
}

struct EditProfileView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let onSaved: () -> Void
    @State private var name = ""
    @State private var description = ""
    @State private var location = ""
    @State private var birthday = ""
    @State private var error: String?
    @State private var busy = false
    @State private var selectingMedia = false
    @State private var mediaTarget = "avatarId"
    @State private var avatar: Record?
    @State private var banner: Record?
    @State private var photo: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var profileFields: [ProfileField] = []
    @State private var restoredProfile = false
    private enum EditingField: Hashable { case name, description, location, birthday }
    @FocusState private var editingField: EditingField?
    private var validationError: String? {
        ProfilePresentation.validationError(name: name, description: description, birthday: birthday, fieldCount: profileFields.count)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("基本资料") {
                    TextField("昵称", text: $name).focused($editingField, equals: .name).accessibilityIdentifier("profile.edit.name")
                    Text("\(ProfilePresentation.length(name)) / 30").font(.caption).foregroundStyle(ProfilePresentation.length(name) > 30 ? Color.red : Color.secondary)
                    TextEditor(text: $description).focused($editingField, equals: .description).scrollContentBackground(.hidden).frame(minHeight: 160).accessibilityLabel("简介").accessibilityIdentifier("profile.edit.description")
                    Text("\(ProfilePresentation.length(description)) / 500").font(.caption).foregroundStyle(ProfilePresentation.length(description) > 500 ? Color.red : Color.secondary)
                    TextField("所在地", text: $location).focused($editingField, equals: .location).accessibilityIdentifier("profile.edit.location")
                    TextField("生日 YYYY-MM-DD", text: $birthday).focused($editingField, equals: .birthday).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("profile.edit.birthday")
                    Text("所在地和生日会显示在个人主页。留空可清除。").font(.caption).foregroundStyle(.secondary)
                }
                mediaRow("头像", field: "avatarId", file: avatar)
                mediaRow("背景图", field: "bannerId", file: banner)
                Section("附加资料") {
                    ForEach($profileFields) { $field in
                        VStack { TextField("名称", text: $field.name); TextField("内容", text: $field.value, axis: .vertical); Button("移除此项", role: .destructive) { profileFields.removeAll { $0.id == field.id } }.buttonStyle(.borderless) }
                    }
                    if profileFields.count < 16 { Button("添加附加资料") { profileFields.append(ProfileField()) } }
                }
                NavigationLink("头像装饰") { AvatarDecorationsView() }
                if let validationError { Text(validationError).foregroundStyle(.red).accessibilityIdentifier("profile.edit.validation") }
                if let error { Text(error).foregroundStyle(.red) }
            }.disabled(busy)
                .puboForm().navigationTitle("编辑资料").toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("收起键盘") { editingField = nil }.accessibilityIdentifier("profile.edit.dismissKeyboard")
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { Task { await save() } }.disabled(busy || validationError != nil).accessibilityIdentifier("profile.edit.save") }
                }.task { guard !restoredProfile else { return }; restoredProfile = true; name = session.user?["name"].string ?? ""; description = session.user?["description"].string ?? ""; location = session.user?["location"].string ?? ""; birthday = session.user?["birthday"].string ?? ""; profileFields = (session.user?["fields"].array ?? []).map { ProfileField(name: $0["name"].string ?? "", value: $0["value"].string ?? "") } }
                .sheet(isPresented: $selectingMedia) { DrivePicker(imagesOnly: true, confirmedSensitiveChoice: { selected in setMedia(selected, sensitiveConfirmed: true) }) { selected in setMedia(selected) } }
                .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
                .onChange(of: photo) { _, item in Task { await upload(item) } }
        }
    }
    private func mediaRow(_ title: String, field: String, file: Record?) -> some View {
        VStack(alignment: .leading) {
            Menu {
                Button("从相册上传") { mediaTarget = field; showPhotos = true }
                Button("从网盘选择") { mediaTarget = field; selectingMedia = true }.accessibilityIdentifier("profile.media.chooseDrive")
            } label: {
                HStack { Text(title); Spacer(); Image(systemName: "chevron.down").font(.caption) }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.compositingGroup().buttonStyle(.borderless).accessibilityIdentifier("profile.media." + field)
            if let file { Text(file["name"].string ?? "已选择图片").font(.caption) }
        }
    }
    private func setMedia(_ file: Record, sensitiveConfirmed: Bool = false) {
        guard file["type"].string?.hasPrefix("image/") == true, !file["isSensitive"].bool || sensitiveConfirmed else { error = "请选择图片；敏感图片需先在网盘选择时明确确认。"; return }
        if mediaTarget == "avatarId" { avatar = file } else { banner = file }
    }
    private func upload(_ item: PhotosPickerItem?) async {
        guard !busy, let item else { return }; busy = true; defer { busy = false; photo = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let type = item.supportedContentTypes.first ?? .image
            let file = try await session.upload(data: data, name: "PUBO-profile-\(UUID().uuidString).\(type.preferredFilenameExtension ?? "jpg")", mime: type.preferredMIMEType ?? "image/jpeg")
            setMedia(file)
        } catch { self.error = error.localizedDescription }
    }
    private func save() async {
        guard !busy else { return }
        if let validationError { error = validationError; return }
        busy = true; defer { busy = false }
        var fields: [String: JSONValue] = ["name": ProfilePresentation.optionalText(name), "description": ProfilePresentation.optionalText(description), "location": ProfilePresentation.optionalText(location), "birthday": ProfilePresentation.optionalText(birthday)]
        fields["fields"] = ProfilePresentation.fields(profileFields.map { ($0.name, $0.value) })
        if let avatar { fields["avatarId"] = .string(avatar.id) }; if let banner { fields["bannerId"] = .string(banner.id) }
        do { _ = try await session.call("i/update", fields, mutation: true); try await session.refreshUser(); onSaved(); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct ProfileField: Identifiable { let id = UUID(); var name = ""; var value = "" }

struct ReportView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    let userID: String
    var context = ""
    @State private var comment = ""
    @State private var error: String?
    @State private var busy = false
    @State private var uncertain = false
    private var validReport: Bool {
        let value = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value != context.trimmingCharacters(in: .whitespacesAndNewlines) && comment.count <= 2048
    }
    var body: some View {
        NavigationStack {
            Form { Text("请描述需要管理员核查的问题，并保留相关消息或帖子链接。"); if uncertain { Text("提交结果尚未确认，请稍后核对；此页不会重复提交。") }; TextEditor(text: $comment).accessibilityIdentifier("report.reason").scrollContentBackground(.hidden).frame(minHeight: 160); if let error { Text(error).foregroundStyle(.red) } }
                .puboForm().navigationTitle("举报用户").task { if comment.isEmpty { comment = context } }.toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("提交") { Task { busy = true; defer { busy = false }; do { _ = try await session.call("users/report-abuse", ["userId": .string(userID), "comment": .string(comment)], mutation: true); dismiss() } catch { self.error = error.localizedDescription; uncertain = (error as? APIError)?.code == "OUTCOME_UNKNOWN" } } }.disabled(busy || uncertain || !validReport) }
                }
        }
    }
}

struct MyAccountView: View {
    private enum AccountCountDestination: Hashable {
        case posts(String), following(String), followers(String), scannedProfile(String)
    }
    @Environment(AppSession.self) private var session
    @State private var showMyQR = false
    @State private var scannedUserID: String?
    var body: some View {
        @Bindable var session = session
        NavigationStack(path: $session.mePath) {
            List {
                if let user = session.user {
                    Section {
                        NavigationLink { ProfileView(userID: user.id) } label: {
                            HStack(spacing: 16) {
                                Avatar(user: user, size: 64)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(user.displayName).font(.title2.bold())
                                    Text("@" + (user["username"].string ?? "")).font(.subheadline).foregroundStyle(.secondary)
                                    Text("个人主页与资料").font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 10)
                        }.accessibilityIdentifier("me.profile")
                        HStack(spacing: 0) {
                            accountCount("动态", count: user["notesCount"].int, identifier: "me.count.posts") {
                                session.mePath.append(AccountCountDestination.posts(user.id))
                            }
                            accountCount("关注", count: user["followingCount"].int, identifier: "me.count.following") {
                                session.mePath.append(AccountCountDestination.following(user.id))
                            }
                            accountCount("关注者", count: user["followersCount"].int, identifier: "me.count.followers") {
                                session.mePath.append(AccountCountDestination.followers(user.id))
                            }
                        }.padding(.vertical, 4)
                    }.listRowBackground(PUBOTheme.panel)
                    Section {
                        NavigationLink { FavoritesView() } label: { Label("我的收藏", systemImage: "star") }
                            .accessibilityIdentifier("me.favorites")
                        NavigationLink { DriveManagerView() } label: { Label("网盘", systemImage: "folder") }
                            .accessibilityIdentifier("me.drive")
                        NavigationLink { ScheduledNotesView() } label: { Label("定时帖子", systemImage: "clock") }
                    }.listRowBackground(PUBOTheme.panel)
                }
                Section {
                    NavigationLink { NotificationsView() } label: {
                        HStack {
                            Label("通知", systemImage: "bell")
                            Spacer()
                            if session.badges.notification {
                                Text("未读").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(PUBOTheme.accent, in: Capsule())
                            }
                        }
                    }.accessibilityIdentifier("me.notifications")
                    NavigationLink { AccountManagerView() } label: { Label("多账号管理", systemImage: "person.2") }
                        .accessibilityIdentifier("me.accounts")
                    NavigationLink { MyAccountSettingsView() } label: { Label("设置", systemImage: "gearshape") }
                        .accessibilityIdentifier("me.settings")
                    NavigationLink { MoreSocialView() } label: { Label("更多功能", systemImage: "square.grid.2x2") }
                }.listRowBackground(PUBOTheme.panel)
            }.puboList().navigationTitle("我的")
                .navigationDestination(for: AppRoute.self) { AppRouteDestination(route: $0) }
                .navigationDestination(for: AccountCountDestination.self) { destination in
                    switch destination {
                    case .posts(let id), .scannedProfile(let id): ProfileView(userID: id)
                    case .following(let id): FollowListView(userID: id, followers: false)
                    case .followers(let id): FollowListView(userID: id, followers: true)
                    }
                }
                .toolbar {
                    PUBOLeadingNavTitle(title: "我的")
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if session.user != nil {
                            Button { scannedUserID = nil; showMyQR = true } label: {
                                Image(systemName: "qrcode").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityIdentifier("me.qrcode")
                            .accessibilityLabel("我的二维码")
                        }
                        NavigationLink { AccountSettingsView() } label: { Image(systemName: "lock.shield").frame(minWidth: 44, minHeight: 44) }
                            .accessibilityLabel("账号与隐私设置")
                    }
                }
                .sheet(isPresented: $showMyQR, onDismiss: {
                    if let id = scannedUserID {
                        scannedUserID = nil
                        session.mePath.append(AccountCountDestination.scannedProfile(id))
                    }
                }) {
                    NavigationStack {
                        MyQRCodeView { id in scannedUserID = id }
                    }
                }
                .onChange(of: session.generation) { _, _ in
                    showMyQR = false
                    scannedUserID = nil
                }
        }
    }
    private func accountCount(_ title: String, count: Int, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(count.formatted()).font(.headline).foregroundStyle(PUBOTheme.text)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }
}

struct MyAccountSettingsView: View {
    @Environment(AppSession.self) private var session
    @State private var error: String?
    @State private var chatScope = "mutual"
    @State private var confirmLogout = false
    @State private var authorization = WebAuthorization()
    @State private var authorizing = false
    private var version: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—") + ")" }
    var body: some View {
        Form {
                Section("私信隐私") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("谁可以发起聊天").font(.subheadline)
                        Picker("谁可以发起聊天", selection: $chatScope) {
                            Text("所有人").tag("everyone"); Text("关注我的人").tag("followers"); Text("我关注的人").tag("following"); Text("仅相互关注").tag("mutual"); Text("不允许").tag("none")
                        }.pickerStyle(.menu).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("仅相互关注：未互相关注的人可发送一条文字留言，回复后可继续聊天。").font(.footnote).foregroundStyle(.secondary)
                    Button("保存接收设置") { Task { do { _ = try await session.call("i/update", ["chatScope": .string(chatScope)], mutation: true); try await session.refreshUser(); error = "设置已保存" } catch { self.error = error.localizedDescription } } }
                }
                .listRowBackground(PUBOTheme.panel)
                Section("账号") {
                    if let user = session.user, AdminAuthorization.canManage(user) { NavigationLink("管理后台") { NativeAdminView() }.accessibilityIdentifier("admin.entry") }
                    NavigationLink("多账号管理") { AccountManagerView() }; NavigationLink("账号与隐私设置") { AccountSettingsView() }; NavigationLink("锁屏推送") { NativePushSettingsView() }
                    if session.authorizationRequired { Text("需要补充授权以使用新增功能。取消授权不会删除草稿。").font(.footnote) }
                    Button(authorizing ? "正在授权…" : "重新授权（保留草稿）") { Task { authorizing = true; defer { authorizing = false }; do { let token = try await authorization.login(api: session.api); try await session.install(token: token); error = "授权已更新，请手动重试原操作。" } catch { self.error = error.localizedDescription } } }.disabled(authorizing)
                    Link("找回密码", destination: Endpoint.origin.appendingPathComponent("reset-password"))
                    Link("更多安全设置", destination: Endpoint.origin.appendingPathComponent("settings/security"))
                    NavigationLink("删除账号") { AdminGate(management: false) { DeleteAccountView() } }
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                }
                .listRowBackground(PUBOTheme.panel)
                Section("关于") {
                    Text("PUBO iPhone · " + version)
                    Text(session.meta["nativePushAvailable"].bool ? "锁屏推送可在账号设置中开启。" : "通知在 App 内更新，当前锁屏推送通道尚未开放。").font(.footnote)
                    Link("隐私政策", destination: safeMediaURL(session.meta["privacyPolicyUrl"].string) ?? Endpoint.origin.appendingPathComponent("privacy.html"))
                    Link("支持与反馈", destination: URL(string: "mailto:qianshou330@gmail.com")!)
                    if let raw = session.meta["tosUrl"].string ?? session.meta["termsOfServiceUrl"].string,
                       let url = safeMediaURL(raw) { Link("服务条款", destination: url) }
                    Link("公开源码", destination: URL(string: "https://github.com/qianshou330-cyber/pubo-ios")!)
                }
                .listRowBackground(PUBOTheme.panel)
                if let error { Text(error).foregroundStyle(.secondary) }
            }.puboForm().navigationTitle("设置").task { chatScope = session.user?["chatScope"].string ?? "mutual" }
                .confirmationDialog("只清除当前账号的登录信息、草稿与待发记录；其他账号保留。", isPresented: $confirmLogout) { Button("退出登录", role: .destructive) { Task { do { try await session.logout() } catch { self.error = error.localizedDescription } } } }
    }
}

struct DeleteAccountView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var password = ""
    @State private var otp = ""
    @State private var confirmed = false
    @State private var error: String?
    @State private var busy = false
    @State private var uncertain = false
    var body: some View {
        Form {
            Text("删除账号会由服务器执行账号清理，无法通过本 App 撤销。请确认后继续。")
            SecureField("输入账号密码", text: $password).textContentType(.password)
            TextField("两步验证代码（如已启用）", text: $otp).textContentType(.oneTimeCode).keyboardType(.numberPad)
            Link("使用网页删除账号", destination: Endpoint.origin.appendingPathComponent("settings/other"))
            Button("申请永久删除账号", role: .destructive) { confirmed = true }.disabled(password.isEmpty || busy || uncertain)
            if uncertain { Text("删除请求结果尚未确认，请先核对账号状态；暂不重复发送。"); Button("核对账号状态") { Task { await reconcile() } }.disabled(busy) }
            if let error { Text(error).foregroundStyle(.red) }
        }.puboForm().navigationTitle("删除账号").confirmationDialog("确认删除你的 PUBO 账号？", isPresented: $confirmed) {
            Button("确认永久删除", role: .destructive) { Task { await remove() } }
        }.privacySensitive().task { uncertain = session.hasPendingAction("delete-account") }
            .onDisappear { password = ""; otp = "" }
            .onChange(of: scenePhase) { _, phase in if phase != .active { password = ""; otp = "" } }
    }
    private func remove() async {
        guard !busy, !uncertain else { return }; busy = true
        defer { busy = false; password = ""; otp = "" }
        do {
            var body: [String: JSONValue] = ["password": .string(password)]; if !otp.isEmpty { body["token"] = .string(otp) }
            try session.markPendingAction("delete-account", pending: true); uncertain = true
            do { _ = try await session.security.call(session: session, path: "i/delete-account", fields: body, mutation: true) }
            catch { if let api = error as? APIError, api.code != "OUTCOME_UNKNOWN" { try session.markPendingAction("delete-account", pending: false); uncertain = false }; throw error }
            try await session.logout()
        } catch { self.error = error.localizedDescription }
    }
    private func reconcile() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            let account = try await session.security.call(session: session, path: "i")
            if account["isDeleted"].bool { try await session.logout() }
            else { error = "账号当前尚未显示删除状态。请稍后再次核对，或通过支持入口确认；删除锁定继续保留。" }
        } catch { self.error = error.localizedDescription }
    }
}


