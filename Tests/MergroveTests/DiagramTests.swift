import AppKit
import Testing
@testable import Mergrove

@MainActor @Suite struct DiagramTests {
    static let library = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/mermaid.min.js").standardizedFileURL
    let diagrams = Diagrams(library: library)

    @Test func mermaidBlocksBecomeDiagramsAndOtherCodeStaysCode() {
        let items = Markdown.blocks("```mermaid\ngraph LR\n  A --> B\n```\n\n```swift\nlet a = 1\n```", repo: "a/b")
        guard items.count == 2, case .diagram("graph LR\n  A --> B") = items[0].block, case .code("let a = 1", "swift") = items[1].block else { Issue.record("\(items)"); return }
    }
    @Test func drawsADiagramAndRemembersIt() async throws {
        let image = try #require(await diagrams.draw("flowchart LR\n  A[One] --> B[Two] --> C[Three]"))
        #expect(image.size.width > image.size.height && image.size.height > 30)
        #expect(await diagrams.draw("flowchart LR\n  A[One] --> B[Two] --> C[Three]") === image)
    }
    @Test func aMistakeInOneDoesNotStopTheNext() async {
        #expect(await diagrams.draw("flowchart LR\n  A[[[ -->") == nil)
        #expect(await diagrams.draw("pie\n  \"Yes\" : 3\n  \"No\" : 1") != nil)
    }
    @Test func withoutTheLibraryThereIsNoDiagram() async {
        #expect(await Diagrams(library: nil).draw("graph LR\n  A --> B") == nil)
    }
}
