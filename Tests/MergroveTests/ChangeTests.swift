import AppKit
import SwiftUI
import Testing
@testable import Mergrove

/// Stands in for GitHub: keeps what was sent and answers as told. Nothing here reaches the network.
final class FakeGitHub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var sent: [(line: String, body: String, login: String?, accept: String?)] = []
    nonisolated(unsafe) static var answer: (code: Int, body: String)? = (200, "{}")
    /// Decides by address and login, for tests that ask more than one thing.
    nonisolated(unsafe) static var route: ((_ line: String, _ body: String, _ login: String?) -> (code: Int, body: String)?)?

    nonisolated(unsafe) static var headers: [String: String] = [:]

    /// Where a file is kept, for answers that only point there.
    nonisolated(unsafe) static var place: String?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var part = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&part, maxLength: part.count), n > 0 { body.append(contentsOf: part[..<n]) }
        }
        Self.sent.append(("\(request.httpMethod ?? "") \(request.url!.absoluteString)", String(decoding: body, as: UTF8.self), request.value(forHTTPHeaderField: "Authorization"), request.value(forHTTPHeaderField: "Accept")))
        let last = Self.sent.last!
        guard let answer = Self.route.map({ $0(last.line, last.body, last.login) }) ?? Self.answer else { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: answer.code, httpVersion: nil, headerFields: Self.headers.merging(answer.code == 302 ? Self.place.map { ["Location": $0] } ?? [:] : [:]) { $1 })!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension OneAtATime { @MainActor @Suite(.serialized) struct ChangeTests {
    let store: Store
    init() {
        FakeGitHub.sent = []; FakeGitHub.answer = (200, "{}"); FakeGitHub.route = nil
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeGitHub.self]
        store = Store(environment: ["MERGROVE_PINS": "a/b"], client: GitHubClient(token: "test", config: config))
    }
    func item(_ id: String, _ date: Double) -> InboxItem {
        InboxItem(id: id, isPullRequest: true, title: id, repo: "a/b", reason: "New reply", date: Date(timeIntervalSince1970: date), target: .thread("a/b", 1))
    }
    func sentBody() throws -> [String: String] { try #require(JSONSerialization.jsonObject(with: Data(FakeGitHub.sent[0].body.utf8)) as? [String: String]) }

    @Test func comment() async throws {
        #expect(await store.apply(.comment("a/b", 12, "Looks \"good\"\nto me")) == nil)
        #expect(FakeGitHub.sent.map(\.line) == ["POST https://api.github.com/repos/a/b/issues/12/comments"] && FakeGitHub.sent[0].login == "Bearer test")
        #expect(try sentBody() == ["body": "Looks \"good\"\nto me"] && store.edits == 1)
    }
    @Test func mergeNamesTheCommitYouSaw() async throws {
        #expect(await store.apply(.merge("a/b", 12, .squash, head: "abc123")) == nil)
        #expect(FakeGitHub.sent.map(\.line) == ["PUT https://api.github.com/repos/a/b/pulls/12/merge"])
        #expect(try sentBody() == ["merge_method": "squash", "sha": "abc123"])
    }
    @Test func closeAndReopen() async throws {
        _ = await store.apply(.setOpen("a/b", 3, isPullRequest: true, false))
        #expect(try sentBody() == ["state": "closed"])
        _ = await store.apply(.setOpen("a/b", 4, isPullRequest: false, true))
        #expect(FakeGitHub.sent.map(\.line) == ["PATCH https://api.github.com/repos/a/b/pulls/3", "PATCH https://api.github.com/repos/a/b/issues/4"])
        #expect(FakeGitHub.sent[1].body == #"{"state":"open"}"#)
    }
    /// Presses a button by its title, in the window or the dialog attached to it.
    func press(_ title: String, in window: @autoclosure () -> NSWindow?) async throws {
        try await button(title, in: window()).performClick(nil)
        try await Task.sleep(for: .seconds(0.5))
    }
    func show(_ view: some View) async throws -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 700, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(store).frame(width: 700, height: 200))
        window.orderBack(nil)
        try await Task.sleep(for: .seconds(0.4))
        return window
    }
    func thread() -> ThreadDetail {
        var thread = ThreadDetail(repo: "a/b", number: 12, title: "Round once", body: "", isPullRequest: true, state: .open, author: nil, created: .now)
        thread.base = "main"; thread.headCommit = "abc123"; thread.mergeStatus = "CLEAN"
        thread.mergeMethods = [.merge, .squash]; thread.canMerge = true; thread.canClose = true
        return thread
    }
    func click(_ window: NSWindow, _ x: Double, _ y: Double) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .seconds(0.05))
        }
        try await Task.sleep(for: .seconds(0.6))
    }

    // Close and Merge sit in the middle of the window, Close on the left.
    @Test func mergingAsksFirst() async throws {
        let window = try await show(ThreadActions(thread: thread())); defer { window.close() }
        try await click(window, 385, 100)
        #expect(FakeGitHub.sent.isEmpty && window.attachedSheet != nil)
        try await press("Squash and merge", in: window.attachedSheet)
        #expect(FakeGitHub.sent.map(\.line) == ["PUT https://api.github.com/repos/a/b/pulls/12/merge"] && store.notice?.text == "Merged b #12")
    }
    /// A long pull request as GitHub describes it, with or without the line about closing at its end.
    func answer(closed: Bool) -> String {
        let close = #"{"__typename":"ClosedEvent","id":"closing","createdAt":"2026-12-24T12:00:00Z","actor":{"login":"me","avatarUrl":null}}"#
        return """
            {"data":{"repository":{"viewerPermission":"READ","mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{"__typename":"PullRequest","number":12,"title":"Long",
            "body":"\(String(repeating: "Another paragraph.\\n\\n", count: 60))","state":"\(closed ? "CLOSED" : "OPEN")","createdAt":"2026-12-24T10:00:00Z","viewerCanClose":true,
            "timelineItems":{"nodes":[\(closed ? close : "")]},"comments":{"nodes":[]}}}}}
            """
    }
    // What closing adds to the end used to stay hidden behind the comment box.
    @Test func closingScrollsToTheLineAboutIt() async throws {
        FakeGitHub.answer = (200, answer(closed: false))
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        window.contentView = NSHostingView(rootView: ThreadPage(repo: "a/b", number: 12).environment(store).frame(width: 800, height: 500))
        window.orderBack(nil)
        try await Task.sleep(for: .seconds(0.8))
        func scroller(_ view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            if let found = view as? NSScrollView, (found.documentView?.frame.height ?? 0) > 900 { return found }
            return view.subviews.lazy.compactMap(scroller).first
        }
        let scroll = try #require(scroller(window.contentView))
        #expect(scroll.documentVisibleRect.minY < 5)
        FakeGitHub.answer = (200, answer(closed: true))
        try await click(window, 735, 412)
        try await press("Close", in: window.attachedSheet)
        try await Task.sleep(for: .seconds(1.2))
        let end = scroll.documentView!.frame.height
        #expect(FakeGitHub.sent.contains { $0.line == "PATCH https://api.github.com/repos/a/b/pulls/12" })
        // The box covers the last 66 points or so of what is visible.
        #expect(end - scroll.documentVisibleRect.maxY < 30, "stopped \(end - scroll.documentVisibleRect.maxY) points short of the end")
    }
    @Test func cancellingSendsNothing() async throws {
        let window = try await show(ThreadActions(thread: thread())); defer { window.close() }
        try await click(window, 320, 100)
        #expect(window.attachedSheet != nil)
        try await press("Cancel", in: window.attachedSheet)
        #expect(FakeGitHub.sent.isEmpty)
    }
    @Test func aRefusedCommentKeepsItsText() async throws {
        store.drafts["a/b#12"] = "Hello"
        FakeGitHub.answer = (403, #"{"message":"This conversation is locked"}"#)
        let window = try await show(Composer(repo: "a/b", number: 12) {}); defer { window.close() }
        try await click(window, 620, 100)
        #expect(FakeGitHub.sent.count == 1 && store.drafts["a/b#12"] == "Hello")
        FakeGitHub.answer = (201, "{}")
        try await click(window, 620, 92)
        #expect(FakeGitHub.sent.count == 2 && store.drafts["a/b#12"] == nil)
    }
    @Test func rerun() async {
        FakeGitHub.answer = (201, "{}")
        #expect(await store.rerun("a/b", 77) == nil)
        #expect(FakeGitHub.sent.map(\.line) == ["POST https://api.github.com/repos/a/b/actions/runs/77/rerun-failed-jobs"] && store.notice?.route == .run("a/b", 77))
    }
    @Test func refusalsGiveGitHubsReason() async {
        FakeGitHub.answer = (409, #"{"message":"Head branch was modified. Review and try the merge again."}"#)
        #expect(await store.apply(.merge("a/b", 12, .merge, head: "old")) == "GitHub said no: Head branch was modified. Review and try the merge again.")
        #expect(store.edits == 0)
    }
    @Test func aLostAnswerIsNotSentAgain() async {
        FakeGitHub.answer = nil
        #expect(await store.apply(.comment("a/b", 1, "Hi"))?.contains("Check whether it worked") == true)
        #expect(FakeGitHub.sent.count == 1)
    }
    @Test func readingMarksAsRead() async throws {
        store.show(.inbox)
        store.take([item("1", 10), item("2", 20)])
        store.markRead([store.inbox[0]]); store.markRead([store.inbox[0]])
        try await Task.sleep(for: .seconds(0.3))
        #expect(FakeGitHub.sent.map(\.line) == ["PATCH https://api.github.com/notifications/threads/1"] && store.unread.map(\.id) == ["2"])
        store.take([item("2", 20)]); #expect(store.inbox.map(\.id) == ["2", "1"])
        store.take([item("2", 20), item("1", 30)]); #expect(store.unread.map(\.id) == ["2", "1"])
    }
    @Test func readOnesStayBelowTheUnread() async throws {
        let home = try JSONDecoder().decode(API.Home.self, from: Data(#"{"mine":{"nodes":[]},"review":{"nodes":[]},"assigned":{"nodes":[]}}"#.utf8))
        func old(_ id: String, _ date: Double) -> InboxItem { var one = item(id, date); one.isRead = true; return one }
        func order() -> [[String]] { [store.inboxGroups.flatMap(\.items).map(\.id), store.readItems.map(\.id)] }
        store.take([item("1", 10), item("2", 20)], [old("4", 40), item("2", 20), item("1", 10), old("3", 5)], home, asked: .now, size: HomeSize())
        #expect(order() == [["2", "1"], ["4", "3"]] && !store.inboxHasMore)
        await store.markAllRead()
        #expect(order() == [[], ["4", "2", "1", "3"]])
        // Somebody answers, and the oldest no longer fits in the answer.
        store.take([item("3", 50)], [item("3", 50), old("4", 40), old("2", 20)], home, asked: .now, size: HomeSize())
        #expect(order() == [["3"], ["4", "2", "1"]])
        // Read on the web in the meantime.
        store.take([], [old("3", 50)], home, asked: .now, size: HomeSize())
        #expect(order() == [[], ["3", "4", "2", "1"]])
    }
    @Test func olderNotificationsComeInPages() async throws {
        func page(_ first: Int, _ count: Int) -> String {
            "[" + (first..<first + count).map { #"{"id":"\#($0)","reason":"mention","unread":false,"updated_at":"2026-12-24T10:00:00Z","subject":{"title":"One","url":null,"type":"Issue"},"repository":{"full_name":"a/b"}}"# }.joined(separator: ",") + "]"
        }
        let home = try JSONDecoder().decode(API.Home.self, from: Data(#"{"mine":{"nodes":[]},"review":{"nodes":[]},"assigned":{"nodes":[]}}"#.utf8))
        FakeGitHub.answer = (200, page(0, 50))
        let latest = try await store.github().notifications(all: 1)
        store.take([], latest, home, asked: .now, size: HomeSize())
        #expect(store.readItems.count == 50 && store.inboxHasMore)
        // One came twice, because something new pushed it to the next page.
        FakeGitHub.answer = (200, page(49, 20))
        await store.showOlder()
        #expect(store.readItems.count == 69 && !store.inboxHasMore && FakeGitHub.sent.last?.line == "GET https://api.github.com/notifications?per_page=50&all=true&page=2")
        store.take([], latest, home, asked: .now, size: HomeSize())
        #expect(store.readItems.count == 69 && !store.inboxHasMore)
        FakeGitHub.answer = (500, "")
        await store.showOlder(); #expect(store.readItems.count == 69 && store.notice?.passed == false)
    }
    @Test func aFailedMarkGoesBackToUnread() async throws {
        FakeGitHub.answer = (500, "")
        store.take([item("1", 10)]); store.markRead(store.inbox)
        try await Task.sleep(for: .seconds(0.3))
        #expect(store.unread.count == 1 && store.notice?.passed == false)
    }
    @Test func markingAllStopsAtTheLastRefresh() async throws {
        store.take([item("1", 10)])
        await store.markAllRead()
        #expect(FakeGitHub.sent.map(\.line) == ["PUT https://api.github.com/notifications"] && FakeGitHub.sent[0].body.contains("last_read_at") && store.unread.isEmpty)
    }
    @Test func mergingIsOfferedOnlyWhenItCanWork() throws {
        func thread(_ status: String, permission: String = "WRITE", draft: Bool = false) throws -> ThreadDetail? {
            let json = """
                {"viewerPermission":"\(permission)","mergeCommitAllowed":false,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"issueOrPullRequest":{"__typename":"PullRequest",
                "number":1,"title":"T","body":"","state":"OPEN","isDraft":\(draft),"createdAt":"2026-12-24T10:00:00Z","baseRefName":"main","headRefName":"x","headRefOid":"abc",
                "mergeStateStatus":"\(status)","viewerCanClose":true,"comments":{"nodes":[]}}}
                """
            let body: API.ThreadAnswer.Body = try GitHubClient.decode(Data(json.utf8))
            return body.model(repo: "a/b")
        }
        let clean = try #require(try thread("CLEAN"))
        #expect(clean.canMerge && clean.canClose && clean.mergeProblem == nil && clean.mergeMethods == [.squash, .rebase] && clean.headCommit == "abc")
        #expect(try thread("DIRTY")?.mergeProblem == "Conflicts with main" && thread("BLOCKED")?.mergeProblem != nil && thread("UNSTABLE")?.mergeProblem == nil)
        #expect(try thread("CLEAN", permission: "READ")?.canMerge == false && thread("CLEAN", draft: true)?.mergeProblem == "Still a draft")
    }
} }

/// Finds a button by its title. A dialog can be there a moment before its buttons are, above all on a busy Mac.
@MainActor func button(_ title: String, in window: @autoclosure () -> NSWindow?) async throws -> NSButton {
    func find(_ view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        return view.subviews.lazy.compactMap(find).first
    }
    for _ in 0..<50 where find(window()?.contentView) == nil { try await Task.sleep(for: .seconds(0.1)) }
    return try #require(find(window()?.contentView), "no button called \(title)")
}
