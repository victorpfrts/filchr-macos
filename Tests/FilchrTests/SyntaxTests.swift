import XCTest
@testable import Filchr

final class SyntaxTests: XCTestCase {
    /// Os tipos encontrados, como [(trecho, tipo)], para as asserções ficarem legíveis.
    private func tokens(_ text: String, _ l: SyntaxLanguage) -> [(String, SyntaxKind)] {
        let ns = text as NSString
        return SyntaxHighlighter.spans(text, language: l).map { (ns.substring(with: $0.range), $0.kind) }
    }
    private func has(_ t: [(String, SyntaxKind)], _ s: String, _ k: SyntaxKind, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(t.contains { $0.0 == s && $0.1 == k }, "esperava \(k) em «\(s)», mas veio \(t.map { "\($0.0):\($0.1)" })", file: file, line: line)
    }

    func testDetectsLanguageByExtensionNameAndShebang() {
        XCTAssertEqual(SyntaxLanguage.detect(path: "Sources/A.swift"), .swift)
        XCTAssertEqual(SyntaxLanguage.detect(path: "a/b.TSX"), .typescript)
        XCTAssertEqual(SyntaxLanguage.detect(path: "README.md"), .markdown)
        XCTAssertEqual(SyntaxLanguage.detect(path: "x/Info.plist"), .html)
        XCTAssertEqual(SyntaxLanguage.detect(path: ".zshrc"), .shell)
        XCTAssertEqual(SyntaxLanguage.detect(path: ".husky/pre-commit", firstLine: "#!/usr/bin/env sh"), .shell)
        XCTAssertEqual(SyntaxLanguage.detect(path: "bin/tool", firstLine: "#!/usr/bin/env python3"), .python)
        XCTAssertEqual(SyntaxLanguage.detect(path: "LICENSE"), .plain)
    }

    func testSwift() {
        let t = tokens("// nota\nimport Foundation\nstruct GitStatus: Equatable {\n    var ahead = 0x1F\n    let s = \"olá \\(x)\"\n    func run() { print(true) }\n}\n", .swift)
        has(t, "// nota", .comment); has(t, "import", .keyword); has(t, "struct", .keyword); has(t, "GitStatus", .type)
        has(t, "0x1F", .number); has(t, "\"olá \\(x)\"", .string); has(t, "run", .function); has(t, "true", .constant)
        XCTAssertFalse(t.contains { $0.0 == "Foundation" && $0.1 == .keyword })
    }

    func testCommentsAndStringsAreReadLeftToRight() {
        let t = tokens("let a = 1 // don't \"quote\" this\nlet b = \"// not a comment\"\n", .swift)
        has(t, "// don't \"quote\" this", .comment)
        has(t, "\"// not a comment\"", .string)
        XCTAssertEqual(t.filter { $0.1 == .string }.count, 1, "o texto dentro do comentário não vira string")
        let sh = tokens("echo \"a # b\" # fim\nx='it'\n", .shell)
        has(sh, "\"a # b\"", .string); has(sh, "# fim", .comment)
    }

    func testKeywordsInsideStringsStayStrings() {
        let t = tokens("let s = \"if else return\"", .swift)
        has(t, "\"if else return\"", .string)
        XCTAssertFalse(t.contains { $0.0 == "if" })
    }

    func testJavaScriptAndTypeScript() {
        let js = tokens("const x = `a ${b}`; // c\nclass Foo extends Bar { run() { return null } }", .javascript)
        has(js, "const", .keyword); has(js, "`a ${b}`", .string); has(js, "// c", .comment); has(js, "Foo", .type); has(js, "null", .constant); has(js, "run", .function)
        let ts = tokens("interface A { n: number }", .typescript)
        has(ts, "interface", .keyword); has(ts, "number", .keyword)
        XCTAssertFalse(tokens("interface A {}", .javascript).contains { $0.0 == "interface" }, "palavra do TypeScript não colore em JS")
    }

    func testJSONKeysStringsNumbersAndConstants() {
        let t = tokens("{\n  \"name\": \"filchr\",\n  \"n\": -1.5e3,\n  \"ok\": true, \"x\": null\n}", .json)
        has(t, "\"name\"", .key); has(t, "\"filchr\"", .string); has(t, "-1.5e3", .number); has(t, "true", .constant); has(t, "null", .constant)
    }

    func testMarkdown() {
        let t = tokens("# Título\n\nTexto **forte** e *itálico* com `código` e [link](http://x.y).\n\n- item\n> citação\n```swift\nlet a = 1\n```\n", .markdown)
        has(t, "# Título", .heading); has(t, "**forte**", .emphasis); has(t, "*itálico*", .emphasis); has(t, "`código`", .string)
        has(t, "[link](http://x.y)", .link); has(t, "-", .keyword); has(t, "> citação", .comment)
        XCTAssertTrue(t.contains { $0.0.hasPrefix("```swift") && $0.1 == .string }, "bloco de código inteiro")
        XCTAssertFalse(t.contains { $0.0 == "let" }, "dentro do bloco não colore palavra-chave")
    }

    func testYAMLShellPythonGoCSS() {
        let y = tokens("name: filchr # app\nlist:\n  - key: 'v'\nflag: true\n", .yaml)
        has(y, "name", .key); has(y, "# app", .comment); has(y, "'v'", .string); has(y, "true", .constant)
        let sh = tokens("#!/bin/sh\nif [ -f \"$HOME/x\" ]; then echo $USER; fi\n", .shell)
        has(sh, "#!/bin/sh", .comment); has(sh, "if", .keyword); has(sh, "$USER", .constant); has(sh, "fi", .keyword)
        let py = tokens("@dec\ndef f(x):\n    \"\"\"doc\"\"\"\n    return None  # fim\n", .python)
        has(py, "@dec", .keyword); has(py, "def", .keyword); has(py, "\"\"\"doc\"\"\"", .string); has(py, "None", .constant); has(py, "# fim", .comment)
        let go = tokens("func main() {\n\tfmt.Println(\"oi\")\n}\n", .go)
        has(go, "func", .keyword); has(go, "\"oi\"", .string)
        let css = tokens("a.btn { color: #fff; margin: 4px; }", .css)
        has(css, "color", .key); has(css, "#fff", .number); has(css, "4px", .number)
    }

    func testHTMLAndSQL() {
        let h = tokens("<!-- c --><div class=\"a\" id='b'>oi</div>", .html)
        has(h, "<!-- c -->", .comment); has(h, "<div", .keyword); has(h, "class", .key); has(h, "\"a\"", .string)
        let q = tokens("SELECT count(*) FROM t WHERE x = 'a' -- fim", .sql)
        has(q, "SELECT", .keyword); has(q, "count", .function); has(q, "'a'", .string); has(q, "-- fim", .comment)
    }

    func testPlainEmptyAndHugeTextsGetNoSpans() {
        XCTAssertTrue(SyntaxHighlighter.spans("x", language: .plain).isEmpty)
        XCTAssertTrue(SyntaxHighlighter.spans("", language: .swift).isEmpty)
        XCTAssertTrue(SyntaxHighlighter.spans(String(repeating: "a", count: SyntaxHighlighter.maxLength + 1), language: .swift).isEmpty)
    }

    func testSpansNeverOverlapAndStayInBounds() {
        let text = "// c\nlet a = \"x\" + 12 /* b */ func f() {}\n`x`"
        for l in SyntaxLanguage.allCases {
            let spans = SyntaxHighlighter.spans(text, language: l)
            var end = 0
            for s in spans { XCTAssertGreaterThanOrEqual(s.location, end, "\(l)"); end = s.location + s.length; XCTAssertLessThanOrEqual(end, (text as NSString).length) }
        }
    }

    func testBigFileIsFast() {
        let line = "func f() { let a = \"texto\" + 12 // comentário\n"
        let text = String(repeating: line, count: 4_000)         // ~180 KB
        let start = Date()
        _ = SyntaxHighlighter.spans(text, language: .swift)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5, "colorir 180 KB tem de ser rápido")
    }

    // MARK: temas

    func testHexRoundTripAndRejectsGarbage() {
        XCTAssertEqual(SyntaxColor(hex: "#FF7AB2")?.hex, "#FF7AB2"); XCTAssertEqual(SyntaxColor(hex: "00ff00")?.hex, "#00FF00")
        XCTAssertNil(SyntaxColor(hex: "#12345")); XCTAssertNil(SyntaxColor(hex: "zzzzzz")); XCTAssertNil(SyntaxColor(hex: ""))
    }

    func testEveryBuiltInThemeIsCompleteAndReadable() {
        XCTAssertEqual(Set(SyntaxThemes.all.map(\.id)).count, SyntaxThemes.all.count, "ids únicos")
        for t in SyntaxThemes.all {
            XCTAssertEqual(Set(t.colors.keys), Set(SyntaxKind.allCases), "\(t.id) define todos os tipos")
            let bg = t.effectiveBackground
            XCTAssertGreaterThanOrEqual(t.foreground.contrast(with: bg), 7, "\(t.id): texto base")
            for k in SyntaxKind.allCases { XCTAssertGreaterThanOrEqual(t.color(k).contrast(with: bg), 3.5, "\(t.id): \(k) legível sobre o fundo") }
        }
    }

    func testOverridesApplyAndInvalidOnesAreIgnored() {
        let t = SyntaxThemes.resolved(id: "filchr", overrides: ["keyword": "#112233", "string": "lixo", "background": "#FFFFFF", "foo": "#000000"])
        XCTAssertEqual(t.color(.keyword).hex, "#112233")
        XCTAssertEqual(t.color(.string), SyntaxThemes.theme(id: "filchr").color(.string), "cor inválida é ignorada")
        XCTAssertEqual(t.background?.hex, "#FFFFFF"); XCTAssertTrue(t.isLight, "fundo claro vira tema claro")
        XCTAssertEqual(SyntaxThemes.theme(id: "não-existe").id, "filchr")
        XCTAssertEqual(SyntaxThemes.cleaned(["keyword": "#112233", "string": "lixo", "foo": "#000000", "foreground": "#FFFFFF"]), ["keyword": "#112233", "foreground": "#FFFFFF"])
    }
}


final class EditorSettingsTests: XCTestCase {
    func testDefaultsAndOldFilesWithoutEditorSettings() throws {
        let s = LayoutSettings()
        XCTAssertTrue(s.editorSyntaxEnabled); XCTAssertEqual(s.editorTheme, "filchr"); XCTAssertTrue(s.editorColorOverrides.isEmpty)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: Data(#"{"listWidth": 500}"#.utf8))
        XCTAssertEqual(old.listWidth, 500); XCTAssertEqual(old.editorTheme, "filchr", "arquivo de ajustes antigo segue válido")
    }

    func testRoundTripAndCleaning() throws {
        var s = LayoutSettings()
        s.editorTheme = "papel"; s.editorSyntaxEnabled = false; s.editorColorOverrides = ["keyword": "#112233", "lixo": "#000000", "string": "nao-e-cor"]
        let back = try JSONDecoder().decode(LayoutSettings.self, from: try JSONEncoder().encode(s))
        XCTAssertEqual(back.editorTheme, "papel"); XCTAssertFalse(back.editorSyntaxEnabled)
        let clean = back.clamped()
        XCTAssertEqual(clean.editorColorOverrides, ["keyword": "#112233"], "só chave conhecida com cor válida")
        var bad = LayoutSettings(); bad.editorTheme = "inexistente"
        XCTAssertEqual(bad.clamped().editorTheme, "filchr")
    }
}
