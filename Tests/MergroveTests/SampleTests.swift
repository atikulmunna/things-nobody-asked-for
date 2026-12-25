import Foundation
import Testing
@testable import Mergrove

/// The sample has to look like the real thing: whatever it lists can be opened, and its numbers agree.
@MainActor struct SampleTests {
    let store = Store(environment: ["MERGROVE_DEMO": "1"])

    @Test func everythingListedCanBeOpened() {
        for t in DemoFeed.threads {
            let thread = store.samplePage("thread/\(t.repo)/\(t.number)") as? ThreadDetail
            #expect(thread?.title == t.title && thread?.body.isEmpty == false, "\(t.repo)#\(t.number)")
        }
        for item in store.inbox {
            switch item.target {
            case .thread(let repo, let number, _): #expect(DemoFeed.thread(repo, number)?.title == item.title)
            case .run(let repo, let id): #expect(store.samplePage("run/\(repo)/\(id)") is Run)
            case .release(let repo, let id): #expect(store.samplePage("release/\(repo)/\(id)") is API.Release)
            default: Issue.record("\(item.title) leads nowhere")
            }
        }
        #expect(DemoFeed.threads.count == Set(DemoFeed.threads.map { "\($0.repo)#\($0.number)" }).count)
        #expect(store.waiting.items.count == 4 && store.mine.items.count > 4)
    }

    @Test func theNumbersAgree() throws {
        for repo in store.repos.values {
            for (kind, count) in [("pulls", repo.pullRequests), ("issues", repo.issues)] {
                let list = try #require(store.samplePage("\(kind)/\(repo.id)/true") as? Listing<ThreadSummary>)
                #expect(list.count == count, "\(repo.id) \(kind)")
            }
            #expect(store.samplePage("readme/\(repo.id)/HEAD") is String)
        }
        for (id, files) in DemoPages.changes {
            let parts = id.split(separator: "#"), thread = try #require(store.samplePage("thread/\(parts[0])/\(parts[1])") as? ThreadDetail)
            let changes = DemoPages.files(files)
            #expect(thread.files == files.count && thread.additions == changes.reduce(0) { $0 + $1.additions } && thread.deletions == changes.reduce(0) { $0 + $1.deletions })
            for commit in thread.commits { #expect(store.samplePage("commit/\(parts[0])/\(commit.id)") is API.FullCommit) }
        }
    }

    @Test func everyFinishedJobHasALog() throws {
        for repo in store.repos.values {
            let runs = try #require(store.samplePage("runs/\(repo.id)") as? Listing<Run>).items
            #expect(Set(runs.map(\.id)).count == runs.count, "\(repo.id)")
            #expect(runs.isEmpty == (DemoFeed.workflow(repo.id) == nil))
            if let latest = repo.run { #expect(runs.contains(latest)) }
            for job in runs.prefix(4).flatMap(\.jobs) where job.hasLog {
                let log = try #require(store.samplePage("log/\(repo.id)/\(job.id)") as? JobLog)
                #expect(log.lines.contains(where: \.isError) == (job.phase == .failed), "\(repo.id) \(job.name)")
                // Every step has its part, and together they are the whole log.
                let steps = job.steps.filter { $0.phase != .skipped }
                #expect(steps.flatMap { log.lines(of: $0.id) } == log.lines && steps.allSatisfy { log.lines(of: $0.id).contains(where: \.isError) == ($0.phase == .failed) }, "\(repo.id) \(job.name)")
            }
        }
    }

    @Test func foldersLeadToFiles() throws {
        let top = try #require(store.samplePage("folder/northwind/storefront/HEAD/") as? [API.Entry])
        #expect(top.first?.isFolder == true && top.contains { $0.path == "README.md" })
        let cart = try #require(store.samplePage("folder/northwind/storefront/HEAD/src/cart") as? [API.Entry])
        #expect(cart.map(\.path) == ["src/cart/store.ts", "src/cart/totals.ts", "src/cart/types.ts"])
        #expect((store.samplePage("file/northwind/storefront/HEAD/src/cart/store.ts") as? CodeFile)?.lines.isEmpty == false)
        #expect(store.samplePage("file/northwind/storefront/HEAD/src/nothing.ts") == nil)
        #expect((store.samplePage("place/northwind/storefront/HEAD/src/cart") as? (ref: String, path: String))?.path == "src/cart")
    }
}
