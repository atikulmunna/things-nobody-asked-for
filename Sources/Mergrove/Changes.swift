import SwiftUI

enum MergeMethod: String, CaseIterable, Sendable {
    case merge, squash, rebase
    var title: String { switch self { case .merge: "Create a merge commit"; case .squash: "Squash and merge"; case .rebase: "Rebase and merge" } }
}

/// Everything the app can change on GitHub. The client sends these and nothing else.
enum Change: Equatable, Sendable {
    case markRead(String)
    /// Only up to a moment, so something that arrived since isn't marked unseen.
    case markAllRead(Date)
    case comment(String, Int, String)
    /// `head` is the commit you were looking at; GitHub refuses if the branch has moved on.
    case merge(String, Int, MergeMethod, head: String)
    case setOpen(String, Int, isPullRequest: Bool, Bool)
    case rerunFailed(String, Int)
    case invite(String, String, role: String)
    case cancelInvitation(String, Int)
    case removeCollaborator(String, String)

    var call: (method: String, path: String, body: [String: any Sendable]) {
        switch self {
        case .markRead(let id): ("PATCH", "notifications/threads/\(id)", [:])
        case .markAllRead(let date): ("PUT", "notifications", ["last_read_at": date.formatted(.iso8601), "read": true])
        case .comment(let repo, let number, let text): ("POST", "repos/\(repo)/issues/\(number)/comments", ["body": text])
        case .merge(let repo, let number, let method, let head): ("PUT", "repos/\(repo)/pulls/\(number)/merge", ["merge_method": method.rawValue, "sha": head])
        case .setOpen(let repo, let number, let isPullRequest, let open):
            ("PATCH", "repos/\(repo)/\(isPullRequest ? "pulls" : "issues")/\(number)", ["state": open ? "open" : "closed"])
        case .rerunFailed(let repo, let run): ("POST", "repos/\(repo)/actions/runs/\(run)/rerun-failed-jobs", [:])
        case .invite(let repo, let login, let role): ("PUT", "repos/\(repo)/collaborators/\(GitHubClient.escape(login))", ["permission": role])
        case .cancelInvitation(let repo, let id): ("DELETE", "repos/\(repo)/invitations/\(id)", [:])
        case .removeCollaborator(let repo, let login): ("DELETE", "repos/\(repo)/collaborators/\(GitHubClient.escape(login))", [:])
        }
    }
}

/// Merge, close and reopen. Merging and closing ask first.
struct ThreadActions: View {
    @Environment(Store.self) private var store
    let thread: ThreadDetail
    var done: () -> Void = {}
    @State private var asksToMerge = false
    @State private var asksToClose = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small) }
            if let note = problem ?? (thread.canMerge ? thread.mergeProblem : nil) {
                Text(note).font(.small).foregroundStyle(problem == nil ? Palette.lichen : Palette.red).lineLimit(2).multilineTextAlignment(.trailing)
            }
            if thread.canClose, thread.isOpen { Button("Close") { asksToClose = true }.buttonStyle(Solid()) }
            if thread.canReopen, thread.state == .closed { Button("Reopen") { send(.setOpen(thread.repo, thread.number, isPullRequest: thread.isPullRequest, true), "Reopened") }.buttonStyle(Solid()) }
            if thread.canMerge, thread.isOpen {
                Button("Merge") { asksToMerge = true }.buttonStyle(Solid(primary: true)).disabled(thread.mergeProblem != nil)
            }
        }
        .fixedSize(horizontal: false, vertical: true).disabled(busy)
        .confirmationDialog("Merge #\(String(thread.number)) into \(thread.base)?", isPresented: $asksToMerge, titleVisibility: .visible) {
            ForEach(thread.mergeMethods, id: \.self) { method in
                Button(method.title) { send(.merge(thread.repo, thread.number, method, head: thread.headCommit), "Merged") }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(mergeNote) }
        .confirmationDialog("Close #\(String(thread.number))\(thread.isPullRequest ? " without merging" : "")?", isPresented: $asksToClose, titleVisibility: .visible) {
            Button("Close", role: .destructive) { send(.setOpen(thread.repo, thread.number, isPullRequest: thread.isPullRequest, false), "Closed") }
            Button("Cancel", role: .cancel) {}
        } message: { Text("“\(thread.title)” in \(thread.repo). You can reopen it later.") }
    }

    private var mergeNote: String {
        let failed = thread.checks.count { $0.phase == .failed }, running = thread.checks.count { $0.phase.isActive }
        var note = "“\(thread.title)” in \(thread.repo)."
        if failed > 0 { note += " \(failed) \(failed == 1 ? "check" : "checks") failed." }
        if running > 0 { note += " \(running) \(running == 1 ? "check hasn't" : "checks haven't") finished." }
        return note
    }
    private func send(_ change: Change, _ done: String) {
        busy = true; problem = nil
        Task {
            problem = await store.apply(change)
            if problem == nil { self.done(); store.say("\(done) \(thread.repo.repoName) #\(thread.number)", route: .thread(thread.repo, thread.number)) }
            busy = false
        }
    }
}

/// The space a page's own box takes at the bottom of the window, so notices can stay clear of it.
struct BottomBar: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Writes a comment. What you typed stays put until GitHub has it.
struct Composer: View {
    @Environment(Store.self) private var store
    let repo: String, number: Int
    let posted: () -> Void
    @State private var sending = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        let key = "\(repo)#\(number)"
        let draft = Binding(get: { store.drafts[key] ?? "" }, set: { store.drafts[key] = $0 })
        let empty = draft.wrappedValue.allSatisfy(\.isWhitespace)
        VStack(alignment: .leading, spacing: 6) {
            if let problem { Text(problem).font(.small).foregroundStyle(Palette.red).padding(.leading, 5) }
            HStack(alignment: .bottom, spacing: 10) {
                // The invisible copy of the text gives the editor its height.
                Text(draft.wrappedValue.isEmpty ? "Write a comment" : draft.wrappedValue + " ")
                    .foregroundStyle(Palette.lichen).opacity(draft.wrappedValue.isEmpty ? 1 : 0).accessibilityHidden(true)
                    .padding(.horizontal, 5).frame(maxWidth: .infinity, maxHeight: 170, alignment: .topLeading)
                    .overlay { TextEditor(text: draft).scrollContentBackground(.hidden).scrollIndicators(.never).focused($focused).accessibilityLabel("Comment") }
                    .font(.system(size: 13.5)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.vertical, 5)
                Button("Comment") {
                    sending = true; problem = nil
                    let text = draft.wrappedValue
                    Task {
                        problem = await store.apply(.comment(repo, number, text))
                        // Anything typed while it was on its way is a new draft.
                        if problem == nil { if store.drafts[key] == text { store.drafts[key] = nil }; posted() }
                        sending = false
                    }
                }
                .buttonStyle(Solid(primary: true)).disabled(empty || sending)
                // Pages underneath stay alive, so only the box you're typing in may answer to the keys.
                .keyboardShortcut(focused ? KeyboardShortcut(.return, modifiers: .command) : nil).help("Post this comment (⌘Return)")
            }
        }
        .padding(.leading, 13).padding(.trailing, 9).padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding(.horizontal, 24).padding(.bottom, 16).padding(.top, 6)
        // What scrolls underneath fades out, instead of showing again below the box.
        .background { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Palette.base, location: 0.5)], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom) }
        .background { GeometryReader { Color.clear.preference(key: BottomBar.self, value: $0.size.height) } }
    }
}
