import SwiftUI
import PUBOCore

struct GuestFeed: View {
    @Environment(AppSession.self) private var session
    @Environment(\.timelineWindowTypeSize) private var feedTypeSize
    @State private var feed = TimelineState()
    @State private var error: String?
    @State private var busy = false
    @State private var more = true
    @State private var requestID = UUID()
    @State private var loadedContext: String?
    @State private var olderCursor: String?
    private var preferences: TimelinePreferences { session.timelinePreferences }
    private var context: String { session.generation.uuidString + preferences.requestKey }
    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("公开动态").font(.headline); Spacer()
                Menu {
                    Toggle("显示转帖", isOn: Binding(get: { preferences.withRenotes }, set: { session.timelinePreferences.withRenotes = $0 }))
                    Toggle("在时间线中显示对他人的回复", isOn: Binding(get: { preferences.withReplies }, set: { session.timelinePreferences.setReplies($0) }))
                    Toggle("显示包含敏感媒体的帖子", isOn: Binding(get: { preferences.withSensitive }, set: { session.timelinePreferences.withSensitive = $0 }))
                    Toggle("仅限媒体", isOn: Binding(get: { preferences.onlyFiles }, set: { session.timelinePreferences.setOnlyFiles($0) }))
                } label: {
                    Text("筛选").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.compositingGroup().accessibilityIdentifier("guest.timeline.filters")
            }
            ForEach(Array(feed.notes.enumerated()), id: \.element.id) { index, note in
                NoteCard(note: note, hideSensitive: !preferences.withSensitive, appearance: .timeline)
                    .onAppear { if index >= feed.notes.count - 5 && more && error == nil { Task { await load() } } }
            }
            if !busy, let error { ErrorBanner(message: error) { Task { await load(reset: feed.notes.isEmpty) } } }
            if busy { ProgressView() }
        }.environment(\.dynamicTypeSize, feedTypeSize)
            .task(id: context) {
                guard loadedContext != context else { return }
                requestID = UUID(); busy = false; loadedContext = nil; feed.reset(); olderCursor = nil; more = true; error = nil
                await load(reset: true)
            }
            .onDisappear { requestID = UUID(); busy = false }
            .onChange(of: preferences) { _, _ in session.saveTimelinePreferences() }
    }
    private func load(reset: Bool = false) async {
        guard !busy, reset || more else { return }
        let attempt = UUID(), requested = context, selected = preferences
        requestID = attempt; busy = true; defer { if requestID == attempt { busy = false } }
        do {
            var fields = selected.parameters; fields["limit"] = .number(20)
            if !reset, let id = olderCursor { fields["untilId"] = .string(id) }
            // Public endpoint and visibility are both enforced. No guest home-timeline call.
            let value = try await session.call("notes/local-timeline", fields)
            try Task.checkCancellation(); guard requestID == attempt, requested == context else { return }
            guard case .array = value else { throw APIError.invalidResponse }
            let raw = Record.list(value)
            let page = raw.filter { $0["visibility"].string == "public" }
            let previousCursor = reset ? nil : olderCursor
            let nextCursor = raw.last?.id
            feed.page(page, older: !reset, preferences: selected, accountID: nil)
            olderCursor = reset ? nextCursor : (nextCursor ?? olderCursor)
            let advanced = reset || (nextCursor != nil && nextCursor != previousCursor)
            more = value.array.count == 20 && nextCursor != nil && advanced
            loadedContext = requested
            error = nil
        } catch is CancellationError {
        } catch { if !Task.isCancelled, requestID == attempt, context == requested { self.error = error.localizedDescription } }
    }
}
