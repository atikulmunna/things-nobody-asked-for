import Foundation

/// What the highlighter has to know about a programming language.
struct Language: Sendable {
    struct Quote: Sendable {
        var open: [UInt16], close: [UInt16], lines = false, escape: UInt16? = 92
        /// A single character, as in C. Rust also uses the same mark for lifetimes, which never close.
        var single = false
        var fills = true
        init(_ open: String, _ close: String? = nil, lines: Bool = false, escape: Character? = "\\", single: Bool = false, fills: Bool = true) {
            self.open = Array(open.utf16); self.close = Array((close ?? open).utf16); self.lines = lines
            self.escape = escape?.utf16.first; self.single = single; self.fills = fills
        }
    }
    enum Shape: Sendable { case code, markup, style, yaml, markdown, make, diff }

    var shape = Shape.code
    var words: Set<String> = [], values: Set<String> = ["true", "false", "null"], types: Set<String> = []
    var comments: [[UInt16]] = [], blocks: [(open: [UInt16], close: [UInt16])] = []
    /// The comment mark only counts after a space, so `$#` and links stay whole.
    var spacedComments = false
    var quotes: [Quote] = []
    var ignoresCase = false
    var capitalsAreTypes = true
    /// Letters besides a-z, 0-9 and _ that belong to words.
    var letters: Set<UInt16> = []
    var variables = false, decorators = false, directives = false
    /// Lines start with a command, as in a terminal.
    var commands = false
    var docker = false
    /// `name = value` at the start of a line, and `[sections]`.
    var assigns = false
    var namesKeys = false
    var regex = false, tags = false
    var rawMark: UInt16?
    /// Code inside a string: `${name}`.
    var filling: [UInt16] = []
    var prefixes: Set<String> = []

    init(_ words: String = "", values: String = "true false null", types: String = "", comments: [String] = [], blocks: [(String, String)] = [], quotes: [Quote] = []) {
        self.words = Self.list(words); self.values = Self.list(values); self.types = Self.list(types)
        self.comments = comments.map { Array($0.utf16) }
        self.blocks = blocks.map { (Array($0.0.utf16), Array($0.1.utf16)) }
        self.quotes = quotes
    }
    private static func list(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
    private func with(_ change: (inout Language) -> Void) -> Language { var copy = self; change(&copy); return copy }

    // MARK: Finding the language

    /// From a file's name.
    static func of(path: String) -> Language? {
        let name = (path.split(separator: "/").last.map(String.init) ?? path).lowercased()
        if name.hasPrefix("dockerfile") || name.hasSuffix(".dockerfile") || name == "containerfile" { return docker }
        if name.hasPrefix(".env") || name.hasPrefix("requirements") { return ini }
        switch name {
        case "makefile", "gnumakefile": return make
        case "cmakelists.txt": return cmake
        case "gemfile", "rakefile", "podfile", "fastfile", "brewfile": return ruby
        case "uv.lock", "poetry.lock", "cargo.lock", "pipfile": return toml
        case ".gitignore", ".dockerignore", ".gitattributes", ".npmignore", ".eslintignore", ".prettierignore", ".editorconfig", ".gitconfig", ".npmrc", ".flake8", "codeowners": return ini
        case ".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile", "gradlew": return shell
        case ".prettierrc", ".eslintrc", ".babelrc": return json
        default: return name.contains(".") ? named[name.split(separator: ".").last.map(String.init) ?? ""] : nil
        }
    }
    /// From the word after ``` in Markdown.
    static func of(fence: String?) -> Language? {
        guard let word = fence?.lowercased().split(whereSeparator: { " ,{:".contains($0) }).first.map(String.init) else { return nil }
        return named[word] ?? named[word.replacing(".", with: "")]
    }

    private static let named: [String: Language] = {
        var all: [String: Language] = [:]
        for (names, language) in [
            ("swift", swift), ("py pyw pyi python python3 py3 ipython sage", python), ("js mjs cjs jsx javascript node es6", javascript), ("ts mts cts typescript", typescript), ("tsx", tsx),
            ("json jsonc json5 ipynb webmanifest jsonl geojson map avsc", json), ("yaml yml", yaml), ("toml", toml), ("ini cfg conf properties env dotenv config editorconfig gitignore service desktop", ini),
            ("sh bash zsh shell console shell-session shellscript terminal fish ksh bats command", shell), ("ps1 psm1 psd1 powershell pwsh posh ps", powershell), ("bat cmd batch dos", batch),
            ("dockerfile docker containerfile", docker), ("makefile make mk mak", make), ("cmake", cmake),
            ("c h", c), ("cpp cc cxx hpp hh hxx c++ ino arduino pde cu cuda glsl hlsl metal vert frag", cpp), ("m mm objc objectivec objective-c", objc), ("cs csharp c#", csharp),
            ("java", java), ("kt kts kotlin gradle groovy scala sc", kotlin), ("dart", dart), ("go golang", go), ("rs rust", rust), ("rb ruby rake gemspec", ruby), ("php", php), ("lua", lua), ("r", r),
            ("sql plpgsql psql mysql postgres postgresql pgsql sqlite", sql), ("html htm xhtml xml svg plist vue svelte mako jinja jinja2 j2 storyboard xib xaml csproj iml entitlements", markup),
            ("css", css), ("scss sass less", scss), ("tf hcl tfvars terraform", hcl), ("sol solidity circom", solidity), ("proto protobuf graphql gql prisma", proto), ("tex latex sty bst cls", tex),
            ("md markdown mdx", markdown), ("diff patch", diff), ("zig", zig),
        ] { for name in names.split(separator: " ") { all[String(name)] = language } }
        return all
    }()

    // MARK: The languages

    private static let double = Quote("\""), one = Quote("'"), letter = Quote("'", single: true)
    private static let slashes = ["//"], stars = [("/*", "*/")]

    static let swift = Language(
        "actor any as associatedtype async await break case catch class continue convenience default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let mutating nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return sending set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet self Self",
        values: "true false nil", comments: slashes, blocks: stars, quotes: [Quote("\"\"\"", lines: true), double]
    ).with { $0.decorators = true; $0.directives = true; $0.filling = Array("\\(".utf16); $0.rawMark = 35 }

    static let python = Language(
        "and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try type while with yield self cls",
        values: "True False None", types: "int str float bool bytes list dict set tuple object complex frozenset range type",
        comments: ["#"], quotes: [Quote("\"\"\"", lines: true), Quote("'''", lines: true), double, one]
    ).with { $0.decorators = true; $0.prefixes = ["r", "b", "f", "u", "t", "rb", "br", "fr", "rf"] }

    static let javascript = Language(
        "as async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield",
        values: "true false null undefined NaN Infinity", comments: slashes, blocks: stars, quotes: [double, one, Quote("`", lines: true)]
    ).with { $0.filling = Array("${".utf16); $0.regex = true; $0.tags = true; $0.letters = [36]; $0.decorators = true }
    static let typescript = javascript.with {
        $0.words.formUnion(list("abstract asserts declare enum implements infer interface is keyof module namespace override private protected public readonly satisfies type unique"))
        $0.types = list("string number boolean any unknown never object symbol bigint")
        $0.tags = false
    }
    /// <T>x is a type in plain TypeScript, and a tag where there can be tags.
    static let tsx = typescript.with { $0.tags = true }

    static let json = Language(comments: slashes, blocks: stars, quotes: [double]).with { $0.namesKeys = true }
    static let yaml = Language(values: "true false null yes no on off ~", comments: ["#"]).with { $0.shape = .yaml; $0.ignoresCase = true }
    static let toml = Language(values: "true false inf nan", comments: ["#"], quotes: [Quote("\"\"\"", lines: true), Quote("'''", lines: true, escape: nil), double, Quote("'", escape: nil)])
        .with { $0.assigns = true; $0.capitalsAreTypes = false }
    static let ini = Language(values: "true false yes no on off", comments: ["#", ";"], quotes: [double]).with { $0.assigns = true; $0.spacedComments = true; $0.capitalsAreTypes = false; $0.ignoresCase = true }

    static let shell = Language(
        "if then else elif fi for while until do done case esac in function select time return exit break continue export local readonly declare typeset unset shift trap set source eval exec",
        values: "", comments: ["#"], quotes: [Quote("\"", lines: true), Quote("'", lines: true, escape: nil, fills: false), Quote("`", lines: true)]
    ).with { $0.spacedComments = true; $0.commands = true; $0.variables = true; $0.filling = Array("$(".utf16); $0.letters = Set("-./:+@%~,*".utf16); $0.capitalsAreTypes = false }
    static let docker = shell.with { $0.docker = true }
    static let make = shell.with { $0.shape = .make }

    static let powershell = Language(
        "begin break catch class continue data do dynamicparam else elseif end enum exit filter finally for foreach from function if in param process return switch throw trap try until using while",
        values: "", types: "string int bool switch array hashtable object datetime double", comments: ["#"], blocks: [("<#", "#>")],
        quotes: [Quote("@\"", "\"@", lines: true, escape: "`"), Quote("@'", "'@", lines: true, escape: nil, fills: false), Quote("\"", lines: true, escape: "`"), Quote("'", lines: true, escape: nil, fills: false)]
    ).with { $0.spacedComments = true; $0.variables = true; $0.ignoresCase = true; $0.letters = [45]; $0.filling = Array("$(".utf16) }
    static let batch = Language("echo set if else exist not goto call exit for in do pause setlocal endlocal shift start cd pushd popd title defined errorlevel off on enabledelayedexpansion", values: "", comments: ["::", "rem ", "REM ", "@rem ", "@REM "], quotes: [Quote("\"", escape: nil)])
        .with { $0.ignoresCase = true; $0.spacedComments = true; $0.capitalsAreTypes = false }

    static let c = Language(
        "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while",
        values: "true false NULL", types: "void int char short long float double signed unsigned bool size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t",
        comments: slashes, blocks: stars, quotes: [double, letter]
    ).with { $0.directives = true }
    static let cpp = c.with {
        $0.words.formUnion(list("alignas alignof and asm catch class co_await co_return co_yield concept consteval constexpr const_cast decltype delete dynamic_cast explicit export final friend mutable namespace new noexcept not operator or override private protected public reinterpret_cast requires static_assert static_cast template this throw try typeid typename using virtual"))
        $0.values.insert("nullptr"); $0.types.formUnion(list("byte boolean word string auto wchar_t"))
    }
    static let objc = c.with { $0.words.formUnion(list("self super id in nonatomic strong weak copy assign readonly readwrite instancetype")); $0.values.formUnion(["nil", "YES", "NO"]); $0.decorators = true }
    static let csharp = Language(
        "abstract as async await base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach get goto if implicit in init interface internal is lock namespace new operator out override params partial private protected public readonly record ref required return sealed set sizeof stackalloc static struct switch this throw try typeof unchecked unsafe using var virtual volatile when where while with yield",
        types: "bool byte char decimal double dynamic float int long nint object sbyte short string uint ulong ushort void", comments: slashes, blocks: stars, quotes: [Quote("\"\"\"", lines: true), double, letter]
    ).with { $0.directives = true; $0.prefixes = ["$", "@"] }
    static let java = Language(
        "abstract assert break case catch class continue default do else enum exports extends final finally for if implements import instanceof interface module native new non-sealed package permits private protected public record return sealed static strictfp super switch synchronized this throw throws transient try var volatile while yield",
        types: "boolean byte char double float int long short void", comments: slashes, blocks: stars, quotes: [Quote("\"\"\"", lines: true), double, letter]
    ).with { $0.decorators = true }
    static let kotlin = Language(
        "abstract actual annotation as break by catch class companion const constructor continue crossinline data def do dynamic else enum expect external final finally for fun get if import in infix init inline inner interface internal is it lateinit lazy match new noinline object open operator out override package private protected public reified return sealed set super suspend switch tailrec this throw trait try typealias val var vararg when where while with",
        types: "boolean byte char double float int long short void", comments: slashes, blocks: stars, quotes: [Quote("\"\"\"", lines: true, escape: nil), double, one]
    ).with { $0.decorators = true; $0.filling = Array("${".utf16) }
    static let dart = Language(
        "abstract as assert async await base break case catch class const continue covariant default deferred do else enum export extends extension external factory final finally for get hide if implements import in interface is late library mixin new of on operator part required rethrow return sealed set show static super switch sync this throw try typedef var when while with yield",
        types: "bool double dynamic int num void", comments: slashes, blocks: stars, quotes: [Quote("'''", lines: true), Quote("\"\"\"", lines: true), double, one]
    ).with { $0.decorators = true; $0.filling = Array("${".utf16); $0.prefixes = ["r"] }
    static let go = Language(
        "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
        values: "true false nil iota", types: "any bool byte comparable complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr",
        comments: slashes, blocks: stars, quotes: [double, letter, Quote("`", lines: true, escape: nil)])
    static let rust = Language(
        "as async await break const continue crate dyn else enum extern fn for if impl in let loop macro_rules match mod move mut pub ref return self static struct super trait type union unsafe use where while",
        values: "true false", types: "bool char f32 f64 i8 i16 i32 i64 i128 isize str u8 u16 u32 u64 u128 usize Self", comments: slashes, blocks: stars, quotes: [Quote("\"", lines: true), letter]
    ).with { $0.rawMark = 35; $0.prefixes = ["b", "c"] }
    static let ruby = Language(
        "alias and begin break case class def defined? do else elsif end ensure extend for if in include module next not or private protected public raise redo require require_relative rescue retry return self super then undef unless until when while yield attr_accessor attr_reader",
        values: "true false nil", comments: ["#"], quotes: [Quote("\"", lines: true), Quote("'", lines: true, fills: false)]
    ).with { $0.spacedComments = true; $0.filling = Array("#{".utf16) }
    static let php = Language(
        "abstract and array as break case catch class clone const continue declare default do echo else elseif enum extends final finally fn for foreach function global if implements include include_once instanceof interface match namespace new or print private protected public readonly require require_once return static switch throw trait try use var while yield",
        types: "bool float int iterable mixed object string void", comments: ["//", "#"], blocks: stars, quotes: [Quote("\"", lines: true), Quote("'", lines: true)]
    ).with { $0.variables = true }
    static let lua = Language("and break do else elseif end for function goto if in local not or repeat return then until while self", values: "true false nil",
                              comments: ["--"], blocks: [("--[[", "]]")], quotes: [Quote("[[", "]]", lines: true, escape: nil), double, one])
    static let r = Language("break else for function if in library next repeat require return source while", values: "TRUE FALSE NULL NA NaN Inf T F", comments: ["#"], quotes: [double, one]).with { $0.letters = [46] }
    static let sql = Language(
        "add all alter and as asc begin between by cascade case check column commit constraint create cross current_date current_timestamp database declare default delete desc distinct do drop each else elsif end enum except exception execute exists explain extension for foreign from full function grant group having if in index inner insert instead intersect into is join key language left like ilike limit loop materialized not notnull of offset on or order outer over partition perform policy primary procedure raise references replace return returning returns revoke right role rollback row rows schema select sequence set table temporary then to transaction trigger truncate type union unique update using values view when where while with",
        values: "true false null", types: "bigint bigserial boolean bool bytea char date decimal double float int integer interval json jsonb numeric real record serial smallint text time timestamp timestamptz uuid varchar void vector precision",
        comments: ["--"], blocks: stars, quotes: [Quote("'", lines: true, escape: nil), Quote("\"", escape: nil)]
    ).with { $0.ignoresCase = true; $0.capitalsAreTypes = false }
    static let hcl = Language("resource data variable output module provider terraform locals backend for in if dynamic", types: "string number bool list map set object any", comments: ["#", "//"], blocks: stars, quotes: [double])
        .with { $0.assigns = true; $0.filling = Array("${".utf16); $0.capitalsAreTypes = false }
    static let cmake = Language("if else elseif endif foreach endforeach while endwhile function endfunction macro endmacro return", values: "ON OFF TRUE FALSE", comments: ["#"], quotes: [Quote("\"", lines: true)])
        .with { $0.variables = true; $0.capitalsAreTypes = false }
    static let solidity = Language(
        "abstract assembly assert break calldata case component constant constructor continue contract delete do else emit enum event external for from function if immutable import include indexed input interface internal is library mapping memory modifier new output override payable pragma private public pure require return returns revert signal storage struct template this throw try unchecked using var view virtual while",
        types: "address bool bytes bytes32 int int256 string uint uint8 uint256", comments: slashes, blocks: stars, quotes: [double, one])
    static let proto = Language("datasource directive enum extend extends fragment generator implements import input interface message model mutation on oneof option optional package query repeated required reserved returns rpc scalar schema service subscription syntax type union",
                                types: "bool bytes double fixed32 fixed64 float int32 int64 string uint32 uint64", comments: ["//", "#"], blocks: stars, quotes: [Quote("\"\"\"", lines: true), double]).with { $0.decorators = true }
    static let zig = Language("align and anytype asm async await break catch comptime const continue defer else enum errdefer error export extern fn for if inline noalias nosuspend or orelse packed pub resume return struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while",
                              values: "true false null undefined", types: "bool f32 f64 i8 i16 i32 i64 u8 u16 u32 u64 usize isize void type noreturn", comments: slashes, quotes: [double, letter]).with { $0.decorators = true }
    static let tex = Language(values: "", comments: ["%"]).with { $0.capitalsAreTypes = false; $0.directives = true }

    static let markup = Language(values: "").with { $0.shape = .markup }
    static let css = Language(blocks: stars, quotes: [double, one]).with { $0.shape = .style }
    static let scss = Language(comments: slashes, blocks: stars, quotes: [double, one]).with { $0.shape = .style }
    static let markdown = Language().with { $0.shape = .markdown }
    static let diff = Language().with { $0.shape = .diff }
}
