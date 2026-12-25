import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import Mergrove

@MainActor struct RunTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func demo(_ t: Double, failing: String? = nil) -> Run {
        DemoRun(id: 1, workflow: "Tests", plan: DemoFeed.tests, start: start, failing: failing).run(at: start + t)
    }
    func runs(_ rows: [(workflow: Int, status: String, conclusion: String?, branch: String)]) throws -> [API.WorkflowRun] {
        let list: [[String: Any]] = rows.enumerated().map { i, r in
            ["id": i, "workflow_id": r.workflow, "run_number": i, "name": "W", "head_branch": r.branch, "status": r.status,
             "conclusion": r.conclusion as Any? ?? NSNull(), "created_at": "2026-12-23T10:00:00Z",
             "run_started_at": "2026-12-23T10:00:00Z", "updated_at": "2026-12-23T10:02:00Z"]
        }
        let decoded: API.Runs = try GitHubClient.decode(JSONSerialization.data(withJSONObject: ["workflow_runs": list]))
        return decoded.workflowRuns
    }
    let now = ISO8601DateFormatter().date(from: "2026-12-24T10:00:00Z")!

    @Test func ringsHaveOneArcPerJob() {
        let arcs = demo(20).arcs
        #expect(arcs.map(\.phase) == [.passed, .running, .waiting] && arcs[1].progress == 0.5 && arcs[2].progress == 0)
        let failed = demo(300, failing: "Integration tests")
        #expect(failed.arcs.map(\.phase) == [.passed, .failed] && failed.culprit == "Integration tests")
        var wide = demo(20); wide.jobs = Array(repeating: wide.jobs[0], count: 20)
        #expect(wide.arcs.count == 1)
    }
    @Test func timeLeftReadsNaturally() {
        #expect(Format.remaining(demo(22), at: start + 22) == "1 min left")
        #expect(Format.remaining(demo(25), at: start + 25) == "50 sec left")
        #expect(Format.remaining(demo(74), at: start + 74) == "Almost done")
        #expect(Format.remaining(demo(74), at: start + 200) == "Slower than usual")
        var run = demo(74); run.typical = nil
        #expect(Format.remaining(run, at: start + 74) == "1m 14s so far")
    }
    @Test func aPassingScheduledJobDoesNotHideAFailure() throws {
        let list = try runs([(1, "completed", "success", "main"), (2, "completed", "failure", "main"), (2, "completed", "success", "main")])
        #expect(API.pick(list, defaultBranch: "main", now: now)?.id == 1)
    }
    @Test func aFixedOrSideBranchFailureIsNotShown() throws {
        let fixed = try runs([(1, "completed", "success", "main"), (2, "completed", "success", "main"), (2, "completed", "failure", "main")])
        #expect(API.pick(fixed, defaultBranch: "main", now: now)?.id == 0)
        let side = try runs([(1, "completed", "success", "main"), (2, "completed", "failure", "try-it")])
        #expect(API.pick(side, defaultBranch: "main", now: now)?.id == 0)
    }
    @Test func aRunInProgressWins() throws {
        let list = try runs([(1, "queued", nil, "main"), (2, "in_progress", nil, "x"), (3, "completed", "failure", "main")])
        #expect(API.pick(list, defaultBranch: "main", now: now)?.id == 1)
        #expect(API.pick([], defaultBranch: "main") == nil)
    }
    @Test func pinning() {
        let store = Store(environment: ["MERGROVE_DEMO": "1"])
        store.togglePin("northwind/runbooks"); #expect(store.pinned.last == "northwind/runbooks")
        store.movePin("northwind/runbooks", to: 0); #expect(store.cards.first?.id == "northwind/runbooks" && store.pinned.count == DemoFeed.pins.count + 1)
        store.movePin("northwind/runbooks", to: 99); #expect(store.pinned.first == "northwind/runbooks")
        store.togglePin("northwind/runbooks"); #expect(!store.isPinned("northwind/runbooks") && store.pinned == DemoFeed.pins)
    }
    @Test func sharedRepositoriesAreSeparate() {
        let store = Store(environment: ["MERGROVE_DEMO": "1"])
        #expect(!store.list.isEmpty && store.list.allSatisfy { $0.owner == DemoFeed.you })
        #expect(store.sharedGroups.map(\.owner) == ["northwind", "openshore-data", "lena-stormberg"] && store.sharedGroups[0].repos.count == 9)
        store.search = "tiles"; #expect(store.inboxGroups.count == 1 && store.list.isEmpty && store.sharedGroups[0].repos.count == 1)
    }
    @Test func pinsWithTheSameNameShowTheirOwner() {
        let store = Store(environment: ["MERGROVE_DEMO": "1"])
        #expect(store.cardTitle(store.cards[0]) == "atlas-api")
        store.togglePin("someone/atlas-api"); #expect(store.cardTitle(store.cards[0]) == "northwind/atlas-api")
    }
    @Test func arrowKeysWalkTheInbox() async throws {
        let store = Store(environment: ["MERGROVE_DEMO": "1"]), ids = store.inboxGroups.flatMap(\.items).map(\.id)
        store.readNext(1); #expect(store.selected == ids[0])
        store.readNext(1); #expect(store.selected == ids[1])
        store.readNext(-1); store.readNext(-1); #expect(store.selected == ids[0])
        store.show(.inbox); store.readNext(1)
        // It takes a second, or longer on a busy Mac. The first item was only passed over, and its second is up sooner.
        for _ in 0..<150 where store.seen.isEmpty { try await Task.sleep(for: .seconds(0.1)) }
        #expect(Array(store.seen.keys) == [ids[1]])
    }
}

struct LinkTests {
    func route(_ link: String) -> Route? { Route(link: URL(string: link)!) }

    @Test func githubLinksOpenInTheApp() {
        #expect(route("https://github.com/a/b") == .repo("a/b"))
        #expect(route("https://github.com/a/b/pull/12/files") == .thread("a/b", 12, .changes))
        #expect(route("https://github.com/a/b/issues/3#issuecomment-9") == .thread("a/b", 3))
        #expect(route("https://github.com/a/b/issues") == .repo("a/b", .issues))
        #expect(route("https://github.com/a/b/actions/runs/77/job/5") == .run("a/b", 77))
    }
    @Test func fileLinksOpenInTheApp() {
        #expect(route("https://github.com/a/b/blob/main/docs/x.md") == .file("a/b", "docs/x.md", ref: "main"))
        let text = Markdown.link(try! AttributedString(markdown: "[a](../x%20y.md) [b](#part) [c](https://c.com)"), "a/b", "docs/deep")
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://github.com/a/b/blob/HEAD/docs/x%20y.md", "https://c.com"])
        #expect(Route.file("a/b", "docs/x y.md").web.absoluteString == "https://github.com/a/b/blob/HEAD/docs/x%20y.md")
    }
    @Test func branchLinksOpenThatBranch() {
        #expect(route("https://github.com/a/b/tree/mactoys") == .repo("a/b", .readme, ref: "mactoys"))
        #expect(route("https://github.com/a/b/tree/fix%2312") == .repo("a/b", .readme, ref: "fix#12"))
        #expect(route("https://github.com/a/b/tree/main/docs") == .file("a/b", "docs", ref: "main"))
        #expect(Route.repo("a/b", .code, ref: "feature/x#1").web.absoluteString == "https://github.com/a/b/tree/feature/x%231")
        let text = Markdown.link(try! AttributedString(markdown: "[a](docs/a.md)"), "a/b", "", "feature/x")
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://github.com/a/b/blob/feature/x/docs/a.md"])
    }
    @Test func branchNamesMayContainSlashes() {
        let names = ["feature/x", "feature/x-2", "feature/x/deep"]
        #expect(API.split("feature/x/docs/a.md", branches: names)! == ("feature/x", "docs/a.md"))
        #expect(API.split("feature/x/deep/a.md", branches: names)! == ("feature/x/deep", "a.md"))
        #expect(API.split("feature/x-2", branches: names)! == ("feature/x-2", "")); #expect(API.split("main/docs", branches: names) == nil)
    }
    @Test func branchesAreSortedNewestFirstAfterTheDefault() {
        let list = Branches(main: "main", found: [("old", 1), ("main", 2), ("new", 9)].map { Branch(name: $0.0, updated: Date(timeIntervalSince1970: $0.1)) }, total: 3)
        #expect(list.found.map(\.name) == ["main", "new", "old"] && list.matching("LD").map(\.name) == ["old"])
        let some = [Branch(name: "a", updated: .now), Branch(name: "b", updated: nil)]
        #expect(Branches(main: "m", found: some, total: 900).found.map(\.name) == ["m", "a", "b"])
        #expect(Branches(main: "m", found: some, total: 2, searched: true).found.map(\.name) == ["a", "b"])
    }
    @Test func otherLinksDoNot() {
        for link in ["https://example.com/a/b", "http://github.com/a/b", "https://github.com/settings/tokens", "https://github.com/a",
                     "https://github.com.evil.com/a/b"] { #expect(route(link) == nil, "\(link)") }
    }
    @Test func notificationsPointAtTheRightPlace() {
        #expect(API.Thread.target("https://api.github.com/repos/a/b/pulls/12", type: "PullRequest", repo: "a/b") == .thread("a/b", 12))
        #expect(API.Thread.target("https://api.github.com/repos/a/b/releases/5", type: "Release", repo: "a/b") == .release("a/b", 5))
        #expect(API.Thread.target(nil, type: "CheckSuite", repo: "a/b") == .repo("a/b", .runs))
    }
}

struct TextTests {
    func piece(_ piece: Markdown.Piece) -> String {
        switch piece {
        case .text(let text): String(text.characters)
        case .image(let p): "image:\(p.alt):\(p.url.absoluteString)" + (p.size == .zero ? "" : ":\(Int(p.size.width))x\(Int(p.size.height))") + (p.share > 0 ? ":\(Int(p.share * 100))%" : "") + (p.link.map { "->\($0.absoluteString)" } ?? "")
        }
    }
    func blocks(_ text: String, breaks: Bool = false) -> [String] {
        words(Markdown.blocks(Markdown.tidy(text, breaks: breaks), repo: "a/b"))
    }
    func words(_ items: [Markdown.Item]) -> [String] {
        items.map {
            switch $0.block {
            case .text(let t): "text:\(String(t.characters))"
            case .heading(let n, let t): "h\(n):\(String(t.characters))"
            case .item(let d, let m, let t): "\(d)\(m):\(String(t.characters))"
            case .code(let c, _): "code:\(c)"
            case .diagram: "diagram"
            case .table(let rows, let titled, _): (titled ? "table:" : "grid:") + rows.map { $0.map { $0.map(piece).joined(separator: "+") }.joined(separator: "|") }.joined(separator: "/")
            case .pictures(let all): all.map { piece(.image($0)) }.joined(separator: " & ")
            case .fold(let fold): "\(fold.isOpen ? "open" : "closed")\(fold.level):\(String(fold.title.characters))\(words(fold.items))"
            case .rule: "rule"
            }
        }
    }
    @Test func markdownBlocks() {
        #expect(blocks("# Hi\n\nSome *text*\n\n- one\n- two\n  1. deep\n\n---") == ["h1:Hi", "text:Some text", "1•:one", "1•:two", "21.:deep", "rule"])
        #expect(blocks("- [x] done\n- [ ] not") == ["1☑:done", "1☐:not"])
        #expect(blocks("| a | b |\n|---|---|\n| 1 | 2 |") == ["table:a|b/1|2"])
        #expect(blocks("```swift\nlet a = [1]\n<b>x</b>\n```") == ["code:let a = [1]\n<b>x</b>"])
    }
    @Test func htmlInMarkdown() {
        #expect(blocks("<h2 align=\"center\">Name</h2>\n<!-- hidden -->\n<img src=\"docs/a.png\" alt=\"Shot\">") == ["h2:Name", "image:Shot:docs/a.png"])
        #expect(blocks("![CI](https://img.shields.io/x.svg)") == [])
        #expect(blocks("Use `Array<Int>` and <https://a.com>") == ["text:Use Array<Int> and https://a.com"])
    }
    @Test func tablesKeepPicturesAndLineBreaks() {
        #expect(blocks("| Tool | Branch |\n|:---:|---|\n| <img src=\"icons/a.png\" width=\"64\" alt=\"Icon\"><br>**A** | [`a`](https://github.com/a/b/tree/a) |\n| one<br/>two <br> three | |")
            == ["table:Tool|Branch/image:Icon:icons/a.png:64x0+A|a/one\ntwo\nthree"])
        #expect(blocks("a | b\n--|--\n1<br>2 | 3\n\nfour<br>five") == ["table:a|b/1\n2|3", "text:four\nfive"])
        #expect(blocks("| a |\n|---|\n| ![CI](https://img.shields.io/x.svg) x |") == ["table:a/x"])
    }
    @Test func tablesInHTMLAreTables() {
        // Indented as people write it, which would be code if the tags were just dropped.
        #expect(blocks("<table>\n  <tr>\n    <td width=\"50%\"><img src=\"a.png\" alt=\"A\"></td>\n    <td><img src=\"b.png\" alt=\"B\"></td>\n  </tr>\n\n  <tr>\n    <td>one | two</td>\n  </tr>\n</table>\n\nAfter")
            == ["grid:image:A:a.png|image:B:b.png/one | two", "text:After"])
        #expect(blocks("<table><thead><tr><th>Key</th><th>Does</th></tr></thead><tr><td><code>a</code><td>First<br>second</table>") == ["table:Key|Does/a|First\nsecond"])
        #expect(blocks("<table></table>\n\nText") == ["text:Text"])
        #expect(blocks("| | |\n|---|---|\n| a | b |") == ["grid:a|b"])
    }
    @Test func picturesStandSideBySide() {
        #expect(blocks("<p align=\"center\">\n  <img src=\"a.webp\" alt=\"A\" width=\"30%\">\n  <img src=\"b.webp\" alt=\"B\" width=\"30%\">\n</p>") == ["image:A:a.webp:30% & image:B:b.webp:30%"])
        #expect(blocks("![A](a.png)<br>![B](b.png)\n\n![C](c.png) and ![D](d.png)") == ["image:A:a.png", "image:B:b.png", "image:C:c.png", "image:D:d.png", "text:and"])
        #expect(blocks("<a href=\"https://a.com/x\"><img src=\"g.png\" width=\"50%\" alt=\"G\"></a>") == ["image:G:g.png:50%->https://a.com/x"])
        #expect(blocks("![L](l.png#gh-light-mode-only) ![D](d.png#gh-dark-mode-only)") == ["image:D:d.png"])
        // As on the web, with a space between two of them.
        #expect(PictureRows.lines([222, 222, 222], in: 740) == [0..<3] && PictureRows.lines([244, 244, 244], in: 740) == [0..<3] && PictureRows.lines([370, 370], in: 740) == [0..<1, 1..<2])
        #expect(PictureRows.lines([740, 100, 600, 100], in: 740) == [0..<1, 1..<3, 3..<4] && PictureRows.lines([], in: 740).isEmpty && PictureRows.lines([900], in: 740) == [0..<1])
    }
    @Test func detailsStayClosed() {
        #expect(blocks("<details>\n<summary><h2>Screenshots</h2></summary>\n\n| a |\n|---|\n| 1 |\n\n</details>\n\n## Next") == [#"closed2:Screenshots["table:a/1"]"#, "h2:Next"])
        // One in another, with code, which is cleaned piece by piece.
        #expect(blocks("<details open><summary><b>Setup</b> steps</summary>\n\n```sh\nmake\n```\n\n<details>\n\nMore\n\n</details>\n</details>\n\nAfter")
            == [##"open0:Setup steps["code:make", "closed0:Details[\"text:More\"]"]"##, "text:After"])
        #expect(blocks("<details><summary>Never closed</summary>\n\nText") == [#"closed0:Never closed["text:Text"]"#] && blocks("</details>\n\nText") == ["text:Text"])
        #expect(blocks("- one\n  <details>\n  <summary>More</summary>\n\n  Words\n\n  </details>\n- two").first == "1•:one")
        #expect(blocks("| a |\n|---|\n| <details><summary>More</summary>Words</details> |") == ["table:a/More\nWords"])
        #expect(blocks("```html\n<details>\n```") == ["code:<details>"])
    }
    @Test func onlyMovingPicturesPlay() throws {
        func gif(_ frames: Int) throws -> Data {
            let data = NSMutableData(), target = try #require(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, frames, nil))
            let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            for i in 0..<frames { context.setFillColor(gray: Double(i % 2), alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2)); CGImageDestinationAddImage(target, try #require(context.makeImage()), nil) }
            CGImageDestinationFinalize(target)
            return data as Data
        }
        #expect(try MovingPicture.moves(gif(3)) && !MovingPicture.moves(gif(1)) && !MovingPicture.moves(Data("no picture".utf8)))
    }
    @Test func indentedHTMLIsNotCode() {
        #expect(blocks("<div>\n    <p>\n        Words\n    </p>\n</div>") == ["text:Words"])
        #expect(blocks("Text\n\n    let a = 1") == ["text:Text", "code:let a = 1"])
    }
    @Test func whatAPageCentersIsCentered() {
        func centered(_ text: String) -> [Bool] { Markdown.blocks(Markdown.tidy(text, breaks: false), repo: "a/b").map(\.centered) }
        let page = "<p align=\"center\">\n  <img src=\"a.png\">\n</p>\n\n<h1 align=\"center\">Name</h1>\n\n<div style=\"text-align: center\">\n\nOne\n\nTwo\n\n</div>\n\nThree"
        #expect(centered(page) == [true, true, true, true, false])
        #expect(blocks(page) == ["image:Image:a.png", "h1:Name", "text:One", "text:Two", "text:Three"])
        let title = "<h1>\n<p align=\"center\">\n  <img src=\"a.png\">\n  <br>Name\n</h1>"
        #expect(blocks(title) == ["image:Image:a.png", "h1:Name"] && centered(title) == [true, true])
        #expect(centered("<p align=\"center\">Never closed\n\nText") == [false, false])
        let columns = Markdown.blocks("| a | b |\n|:---:|---|\n| 1 | 2 |", repo: "a/b").compactMap { if case .table(_, _, let centered) = $0.block { centered } else { nil } }
        #expect(columns == [[0]])
    }
    @Test func picturesKeepTheirSize() {
        #expect(blocks("<img width=160 src='a.png'>") == ["image:Image:a.png:160x0"]); #expect(blocks("<img src=\"a.png\" height=\"40px\" data-width=\"9\">") == ["image:Image:a.png:0x40"])
        #expect(blocks("<img src=\"a.png\" width=\"50%\">") == ["image:Image:a.png:50%"])
    }
    @Test func picturesKeepTheirLinks() {
        #expect(blocks("<p align=\"center\">\n  <a href=\"https://github.com/a/b/releases/download/v1/A.dmg\"><img src=\"docs/download.png\" width=\"208\" alt=\"Download\"></a>\n</p>")
            == ["image:Download:docs/download.png:208x0->https://github.com/a/b/releases/download/v1/A.dmg"])
        #expect(blocks("[![Shot](a.png)](docs/b.md) and [![Top](c.png)](#top)") == ["image:Shot:a.png->https://github.com/a/b/blob/HEAD/docs/b.md", "image:Top:c.png", "text:and"])
        #expect(blocks("| a |\n|---|\n| [![Get](g.png)](https://a.com/x) |") == ["table:a/image:Get:g.png->https://a.com/x"])
        #expect(blocks("[![A](a.png#gh-dark-mode-only) ![B](b.png \"B\")](https://a.com/badge) text") == ["image:A:a.png->https://a.com/badge & image:B:b.png->https://a.com/badge", "text:text"])
        #expect(blocks("| a |\n|---|\n| <a href=\"https://a.com/x\"><img src=\"g.png\" width=\"64\" alt=\"G\"><br>**Name**</a> |") == ["table:a/image:G:g.png:64x0->https://a.com/x+Name"])
        // Nothing from another site loads on its own, so these stay words that link.
        #expect(blocks("[![CI](https://img.shields.io/x.svg)](https://a.com) [![Tip](https://b.com/tip.png)](https://b.com)") == ["text:CI Tip"])
        #expect(blocks("`[![A](a.png)](b)`") == ["text:[![A](a.png)](b)"])
    }
    @Test func commentsKeepLineBreaks() {
        #expect(blocks("one\ntwo", breaks: true) == ["text:one\ntwo"]); #expect(blocks("one\ntwo") == ["text:one two"])
    }
    @Test func issueNumbersBecomeLinks() {
        let text = Markdown.link(AttributedString("See #12, not a#3"), "a/b")
        #expect(text.runs.compactMap(\.link).map(\.absoluteString) == ["https://github.com/a/b/issues/12"])
    }
    @Test func diffs() {
        let lines = DiffLine.parse("@@ -10,3 +10,3 @@ func go()\n same\n-old\n+new\n\\ No newline at end of file")
        #expect(lines.map(\.kind) == [.hunk, .same, .removed, .added] && lines[0].text == "func go()")
        #expect(lines[1].old == 10 && lines[2].old == 11 && lines[3].new == 11)
    }
    @Test func logs() {
        let lines = LogText.parse("\u{FEFF}2026-12-23T10:00:00.1234567Z ##[group]Build\n2026-12-23T10:00:01.0Z \u{1B}[31mred\u{1B}[0m\n2026-12-23T10:00:02.0Z ##[endgroup]\n2026-12-23T10:00:03.0Z ##[error]Broke")
        #expect(lines == [.init(text: "Build", isError: false, isHeading: true, written: 20261223100000), .init(text: "red", isError: false, isHeading: false, written: 20261223100001),
                          .init(text: "Broke", isError: true, isHeading: false, written: 20261223100003)])
        #expect(LogText.parse("no time").first?.written == 0)
    }
    @Test func everyStepHasItsPartOfTheLog() throws {
        func at(_ second: Int) -> Date { Date(timeIntervalSince1970: 1_798_156_800 + Double(second)) }
        func line(_ second: Double, _ text: String) -> String { "\(at(Int(second)).ISO8601Format().dropLast()).\(Int(second * 10) % 10)000000Z \(text)" }
        func step(_ id: Int, _ second: Int?, _ phase: Phase = .passed) -> Step { Step(id: id, name: "\(id)", phase: phase, started: second.map(at)) }
        let log = LogText.parse([line(0, "Current runner version"), line(1.2, "Complete job name: check"), line(1.4, "##[group]Run actions/checkout@v5"), line(1.5, "##[endgroup]"), line(3, "Fetched"),
                                 // Two that begin in the same second, and one that prints nothing special first.
                                 line(4.1, "##[group]Run make"), line(4.2, "built"), line(4.6, "##[group]Run make test"), line(4.9, "##[error]1 failed"), line(9, "Uploading"), line(9.5, "Post job cleanup."), line(9.9, "Cleaning up orphan processes")].joined(separator: "\n"))
        let parts = LogText.parts(log, of: [step(1, 0), step(2, 1), step(3, 4), step(4, 4, .failed), step(5, 5, .skipped), step(6, 7), step(7, 9), step(8, 9), step(9, 11), step(10, nil)])
        func text(_ step: Int) -> [String] { JobLog(lines: log, parts: parts).lines(of: step).map(\.text) }
        #expect(text(1) == ["Current runner version", "Complete job name: check"] && text(2) == ["Run actions/checkout@v5", "Fetched"] && text(3) == ["Run make", "built"] && text(4) == ["Run make test", "1 failed"])
        // Seven only started, so its first line is the first one after that.
        #expect(text(6) == ["Uploading"] && text(7) == ["Post job cleanup."] && text(8) == ["Cleaning up orphan processes"] && text(9).isEmpty)
        #expect(JobLog(lines: log, parts: parts).lines(of: nil) == log)
        // Without times the log stays in one piece.
        #expect(LogText.parts(LogText.parse("a\nb"), of: [step(1, 0), step(2, 1)]).isEmpty)
    }
}
