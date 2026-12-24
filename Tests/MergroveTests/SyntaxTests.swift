import Foundation
import SwiftUI
import Testing
@testable import Mergrove

@Suite struct SyntaxTests {
    /// The colored pieces, as "kind:text".
    func colors(_ text: String, _ language: Language?) -> [String] {
        let units = Array(text.utf16)
        return Syntax.paint(text, language).map { "\($0.kind):" + String(decoding: units[$0.start..<$0.end], as: UTF16.self) }
    }

    @Test func findsTheLanguage() {
        for name in ["a/b.py", "x.tsx", "Dockerfile", "deploy/api.Dockerfile", "Makefile", "ci.yml", ".gitignore", "App.kt", "run.PS1", ".env.example", "uv.lock", "sketch.ino", "note.ipynb"] { #expect(Language.of(path: name) != nil, "\(name)") }
        for name in ["LICENSE", "notes.txt", "data.csv", "yarn.lock"] { #expect(Language.of(path: name) == nil, "\(name)") }
        for fence in ["python", "Bash", "js", "ts {1,3}", "c++", "yaml title=x", ".env"] { #expect(Language.of(fence: fence) != nil, "\(fence)") }
        #expect(Language.of(fence: nil) == nil && Language.of(fence: "") == nil && Language.of(fence: "text") == nil)
    }

    @Test(arguments: [
        ("a.py", "@app.get(\"/x\")\ndef go(n: int = 3) -> str:  # hi\n    return f'{n}' if n else None", "call:@app.get string:\"/x\" keyword:def call:go type:int number:3 type:str comment:# hi keyword:return string:f'{n}' keyword:if keyword:else number:None"),
        ("a.ts", "const a = `x ${b(\"}\")} y` // don't\nlet r = /[\"'`/]+/g.test(s)", "keyword:const string:`x  call:b string:\"}\" string: y` comment:// don't keyword:let string:/[\"'`/]+/g call:test"),
        ("a.tsx", "<Card title=\"A\">It's {n}</Card>", "type:Card key:title string:\"A\" type:Card"),
        ("b.tsx", "return <p>If {a ? <b>Not</b> : f(x)} is</p>;\nconst n = useState<Mode>(1), g = <T,>(x: T) => x < n", "keyword:return keyword:p keyword:b keyword:b call:f keyword:p keyword:const type:Mode number:1 type:T type:T"),
        ("a.swift", "let s = \"a \\(f(\"b\")) c\" /* x /* */", "keyword:let string:\"a  call:f string:\"b\" string: c\" comment:/* x /* */"),
        ("a.rs", "fn f<'a>(x: &'a str) -> char { 'z' } // r\nlet j = r#\"{\"a\": 1}\"#;", "keyword:fn call:f type:str type:char string:'z' comment:// r keyword:let string:r#\"{\"a\": 1}\"#"),
        ("a.json", "{\"a\": [1, true, \"b\"]}", "key:\"a\" number:1 number:true string:\"b\""),
        ("a.yml", "on: push\nsteps:\n  - run: |\n      npm ci # x\n    env:\n      A: \"1\"", "key:on key:steps key:run call:npm comment:# x key:env key:A string:\"1\""),
        ("a.sh", "PORT=80 npm start --prod | grep -v \"$(date)\" > /tmp/x\ncat <<EOF\nit's\nEOF\nif [ -f a ]; then echo $HOME; fi", "key:PORT call:npm key:--prod call:grep key:-v string:\" call:date string:\" call:cat string:<<EOF string:it's\nEOF\n keyword:if key:-f keyword:then call:echo key:$HOME keyword:fi"),
        ("Dockerfile", "FROM node:22 AS build\nRUN npm ci \\\n  && npm run build\nCOPY --from=build /a /b", "keyword:FROM keyword:AS keyword:RUN call:npm call:npm keyword:COPY key:--from"),
        ("a.html", "<!-- c --><a href='x'>don't</a><script>let a = 1</script><b>", "comment:<!-- c --> keyword:a key:href string:'x' keyword:a keyword:script keyword:let number:1 keyword:script keyword:b"),
        ("a.css", ".card:hover { color: #fff; margin: 4px } @media (min-width: 9px) { a { top: 0 } }", "type:.card call::hover key:color number:#fff key:margin number:4px keyword:@media key:min-width number:9px keyword:a key:top number:0"),
        ("a.sql", "SELECT id FROM users WHERE name = 'x' -- y", "keyword:SELECT keyword:FROM keyword:WHERE string:'x' comment:-- y"),
        ("a.toml", "[tool.x]\nname = \"a\" # b\nlist = [\n  [\"c\"],\n]", "type:[tool.x] key:name string:\"a\" comment:# b key:list string:\"c\""),
        ("a.ps1", "<# a #>\n$x = Get-Item -Path 'C:\\'\nif ($x -eq $null) { return }", "comment:<# a #> key:$x call:Get-Item key:-Path string:'C:\\' keyword:if key:$x key:-eq key:$null keyword:return"),
        ("a.c", "#include <stdio.h>\nint main(void) { return 'a'; }", "keyword:#include string:<stdio.h> type:int call:main type:void keyword:return string:'a'"),
        ("a.md", "# Title\nuse `x` and [y](z)", "keyword:# Title string:`x` key:z"),
    ]) func colorsCode(_ file: String, _ code: String, _ expected: String) {
        let found = colors(code, Language.of(path: file)).joined(separator: " ")
        #expect(found == expected)
    }

    @Test func aDiffReadsBothVersionsByThemselves() {
        // The removed line opens a text that never closes; the lines after it must not suffer.
        let lines = DiffLine.parse("@@ -1,3 +1,3 @@\n import a\n-x = \"\"\"old\n+x = 1\n return x", path: "a.py")
        #expect(lines.map { $0.paint.map(\.kind) } == [[], [.keyword], [.string], [.number], [.keyword]])
        // This part starts inside a text and a comment that began further up.
        let text = DiffLine.parse("@@ -5,3 +5,3 @@\n it's the end\n \"\"\"\n+import b", path: "a.py")
        #expect(text.map { $0.paint.map(\.kind) } == [[], [.string], [.string], [.keyword]])
        let comment = DiffLine.parse("@@ -5,3 +5,3 @@\n  * for you\n  */\n+const b = 1", path: "a.ts")
        #expect(comment.map { $0.paint.map(\.kind) } == [[], [.comment], [.comment], [.keyword, .number]])
        // After a function's first line the same mark starts a text instead.
        let start = DiffLine.parse("@@ -5,2 +5,3 @@\n def go():\n     \"\"\"\n+    import c", path: "a.py")
        #expect(start.last?.paint.map(\.kind) == [.string])
        #expect(DiffLine.parse("@@ -1 +1 @@\n+hello", path: "a.txt").last?.paint == [])
    }

    @Test func theTextStaysTheSame() {
        let code = "let 👩‍👩‍👧 = \"é\\n😀\" // ünï\r\n"
        let paint = Syntax.paint(code, .swift)
        #expect(String(Syntax.colored(code, paint).characters) == code && paint.count == 3)
    }

    static let everything = ["py", "ts", "tsx", "js", "json", "yml", "toml", "ini", "sh", "ps1", "bat", "dockerfile", "mk", "cmake", "cpp", "m", "cs", "java", "kt", "dart", "go", "rs", "rb", "php", "lua", "r", "sql", "html", "css", "scss", "tf", "sol", "proto", "zig", "tex", "md", "diff", "swift"]

    /// Code arrives cut off, mixed up and in the wrong language. Colors must stay in order, inside the text and apart from each other.
    @Test(arguments: everything) func survivesAnything(_ name: String) throws {
        let language = try #require(Language.of(fence: name))
        let parts = ["\"", "'", "`", "\"\"\"", "'''", "/*", "*/", "//", "#", "<#", "${", "$(", "}", ")", "{", "(", "\\", "\n", " ", "<!--", "<script>", "</script", "<a b='", ">", "@", "$", "r#\"", "\"#", "<<EOF\n", "EOF", "- run: |\n", "  a: b\n", "é", "😀", "x", "if", "Foo", "12.5e-3", "0x", ":", "=", "[", "]", "/", "|", "-", "--x", "\t", "\r\n", "{{", "}}", "&amp;", ";", "."]
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % n }
        for _ in 0..<150 {
            let code = (0..<next(60)).map { _ in parts[next(parts.count)] }.joined()
            var at = 0
            for piece in Syntax.paint(code, language) {
                guard piece.start >= at, piece.end > piece.start, piece.end <= code.utf16.count else { Issue.record("\(name): \(piece) in \(code.debugDescription)"); return }
                at = piece.end
            }
        }
    }
    @Test(.timeLimit(.minutes(1)), arguments: everything) func neverGetsStuck(_ name: String) throws {
        let language = try #require(Language.of(fence: name))
        for part in ["${`", "\"$(", "\"\\(", "'", "\"", "<<A ", "<script>", "<a>", "<a b={", "{{", "/*", "r#\"", "- - ", "a:b{", "[/", "$(("] {
            let clock = ContinuousClock.now
            _ = Syntax.paint(String(repeating: part, count: 20_000), language)
            #expect(clock.duration(to: .now) < .seconds(8), "\(name) with \(part)")
        }
    }

    @Test @MainActor func everyColorIsReadable() {
        let plain = EnvironmentValues()
        func light(_ color: Color) -> Double { let c = color.resolve(in: plain); return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue) }
        func check(_ name: String, _ ink: Color, on back: Color, _ place: String) {
            let a = light(ink), b = light(back)
            #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5, "\(name) on \(place)")
        }
        let code = [("a page", Palette.base), ("a panel", Palette.surface), ("an added line", Palette.added), ("a removed line", Palette.removed)]
        for (place, back) in code {
            for kind in Paint.Kind.allCases { check("\(kind)", kind.color, on: back, place) }
            check("a line number", back.mix(with: Palette.lichen, by: 0.85, in: .device), on: back, place)
        }
        // Lines that didn't change step back a little, but not out of sight.
        for kind in Paint.Kind.allCases { check("\(kind) on an unchanged line", Palette.base.mix(with: kind.color, by: 0.8, in: .device), on: Palette.base, "a page") }
        let words = [("text", Palette.mist), ("quiet text", Palette.lichen), ("blue", Palette.blue), ("green", Palette.green), ("merged", Palette.merged), ("teal", Palette.teal), ("pink", Palette.pink), ("amber", Palette.amber), ("red", Palette.red)]
        for (place, back) in code + [("a selected row", Palette.raised)] { for (name, ink) in words { check(name, ink, on: back, place) } }
        check("its name", Palette.onDeep, on: Palette.deep, "the main button")
        for color in Diagrams.pigments { check("writing", Palette.base, on: Color(hex: color), "a chart's \(String(color, radix: 16))") }
    }

    @Test func colorsSayHowThingsStand() {
        #expect(ThreadState.open.color(isPullRequest: true) == Palette.green && ThreadState.open.color(isPullRequest: false) == Palette.green)
        #expect(ThreadState.merged.color(isPullRequest: true) == Palette.merged && ThreadState.draft.color(isPullRequest: true) == Palette.lichen)
        // Turning a pull request down is bad news. Closing an issue isn't.
        #expect(ThreadState.closed.color(isPullRequest: true) == Palette.red && ThreadState.closed.color(isPullRequest: false) == Palette.lichen)
    }
    @Test func whatIsUpToYouStandsOut() throws {
        func item(_ reason: String) throws -> InboxItem {
            let json = #"{"id":"1","reason":"\#(reason)","updated_at":"2026-12-24T10:00:00Z","subject":{"title":"A","url":null,"type":"Issue"},"repository":{"full_name":"a/b"}}"#
            let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase; decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(API.Thread.self, from: Data(json.utf8)).model
        }
        let asked = try item("review_requested"), reply = try item("comment")
        #expect(asked.isUpToYou && asked.reason == "Review requested")
        #expect(!reply.isUpToYou && reply.reason == "New reply")
    }
}
