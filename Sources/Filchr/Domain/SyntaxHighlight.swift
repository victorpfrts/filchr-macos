import Foundation

/// Os tipos de trecho que ganham cor no texto de um arquivo.
enum SyntaxKind: String, CaseIterable, Codable {
    case keyword, string, comment, number, type, function, constant, key, heading, link, emphasis

    /// Nome para a tela de Ajustes.
    var label: String {
        switch self {
        case .keyword: return "Palavra-chave"
        case .string: return "Texto entre aspas"
        case .comment: return "Comentário"
        case .number: return "Número"
        case .type: return "Tipo"
        case .function: return "Função"
        case .constant: return "Constante"
        case .key: return "Chave (JSON, YAML, HTML)"
        case .heading: return "Título (Markdown)"
        case .link: return "Link"
        case .emphasis: return "Ênfase"
        }
    }
}

/// Um trecho colorido, em unidades UTF-16 (o que o NSTextView usa).
struct SyntaxSpan: Equatable {
    let location: Int
    let length: Int
    let kind: SyntaxKind
    var range: NSRange { NSRange(location: location, length: length) }
}

enum SyntaxLanguage: String, CaseIterable {
    case swift, javascript, typescript, json, markdown, yaml, shell, python, go, csharp, css, html, sql, plain

    /// Pela extensão, pelo nome do arquivo ou, sem extensão, pela primeira linha (#!/bin/sh).
    static func detect(path: String, firstLine: String? = nil) -> SyntaxLanguage {
        let name = (path as NSString).lastPathComponent.lowercased()
        switch (name as NSString).pathExtension {
        case "swift": return .swift
        case "js", "jsx", "mjs", "cjs": return .javascript
        case "ts", "tsx", "mts", "cts": return .typescript
        case "json", "jsonc", "json5", "webmanifest": return .json
        case "md", "markdown", "mdx": return .markdown
        case "yml", "yaml": return .yaml
        case "sh", "bash", "zsh", "command", "env": return .shell
        case "py", "pyw": return .python
        case "go": return .go
        case "cs": return .csharp
        case "css", "scss", "less": return .css
        case "html", "htm", "xml", "svg", "plist", "xhtml", "xib", "storyboard": return .html
        case "sql": return .sql
        default: break
        }
        if [".zshrc", ".bashrc", ".bash_profile", ".zprofile", ".profile", ".env", ".gitignore", ".dockerignore", ".husky", "makefile", "dockerfile"].contains(name) { return .shell }
        if let first = firstLine, first.hasPrefix("#!") {
            if first.contains("python") { return .python }
            if first.contains("node") { return .javascript }
            if first.contains("sh") { return .shell }
        }
        return .plain
    }
}

/// Colore o texto por regras (sem gramática completa): bom o bastante para ler, simples de manter. Puro.
/// Comentários e textos entre aspas saem de uma única expressão, lida da esquerda para a direita (um apóstrofo dentro de um comentário
/// não abre texto); o resto só vale onde nada foi reivindicado antes.
enum SyntaxHighlighter {
    static let maxLength = 400_000          // acima disto o arquivo abre sem cor (a edição não pode travar)

    static func spans(_ text: String, language: SyntaxLanguage) -> [SyntaxSpan] {
        guard language != .plain, !text.isEmpty else { return [] }
        let ns = text as NSString
        let len = ns.length
        guard len <= maxLength else { return [] }
        var claimed = [Bool](repeating: false, count: len)
        var out: [SyntaxSpan] = []
        for rule in rules(for: language) {
            rule.regex.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: len)) { m, _, _ in
                guard let m else { return }
                let found: (NSRange, SyntaxKind)?
                if rule.groupKinds.isEmpty { found = (m.range(at: rule.group), rule.kind) }
                else { found = rule.groupKinds.lazy.compactMap { g, k -> (NSRange, SyntaxKind)? in m.range(at: g).location == NSNotFound ? nil : (m.range(at: g), k) }.first }
                guard let (r, kind) = found, r.location != NSNotFound, r.length > 0, r.location + r.length <= len else { return }
                var free = true
                for i in r.location..<(r.location + r.length) where claimed[i] { free = false; break }
                guard free else { return }
                for i in r.location..<(r.location + r.length) { claimed[i] = true }
                out.append(SyntaxSpan(location: r.location, length: r.length, kind: kind))
            }
        }
        return out.sorted { $0.location < $1.location }
    }

    // MARK: regras

    private struct Rule {
        let regex: NSRegularExpression
        let kind: SyntaxKind
        let group: Int
        let groupKinds: [(Int, SyntaxKind)]          // quando a regra junta várias alternativas, cada grupo tem o seu tipo
    }

    private static func r(_ pattern: String, _ kind: SyntaxKind, group: Int = 0, _ options: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options), kind: kind, group: group, groupKinds: [])
    }

    /// Várias alternativas numa expressão só; `kinds[i]` é o tipo do grupo i + 1.
    private static func lex(_ pattern: String, _ kinds: [SyntaxKind], _ options: NSRegularExpression.Options = []) -> Rule {
        Rule(regex: try! NSRegularExpression(pattern: pattern, options: options), kind: .comment, group: 0, groupKinds: kinds.enumerated().map { ($0.offset + 1, $0.element) })
    }

    private static func words(_ list: String) -> String { #"\b(?:"# + list.split(separator: " ").joined(separator: "|") + #")\b"# }

    private static let blockComment = #"/\*[\s\S]*?(?:\*/|\z)"#
    private static let dq = #""(?:\\.|[^"\\\n])*""#
    private static let sq = #"'(?:\\.|[^'\\\n])*'"#
    private static let number = #"\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)\b"#
    private static let typeName = #"\b[A-Z][A-Za-z0-9_]*\b"#
    private static let call = #"\b[a-z_$][A-Za-z0-9_$]*(?=\()"#

    private static let cache: [SyntaxLanguage: [Rule]] = {
        var all: [SyntaxLanguage: [Rule]] = [:]
        for l in SyntaxLanguage.allCases { all[l] = build(l) }
        return all
    }()

    private static func rules(for l: SyntaxLanguage) -> [Rule] { cache[l] ?? [] }

    private static func build(_ l: SyntaxLanguage) -> [Rule] {
        switch l {
        case .plain: return []
        case .swift:
            return [
                lex("(\(blockComment))|(//[^\\n]*)|(\"\"\"[\\s\\S]*?(?:\"\"\"|\\z))|(\(dq))", [.comment, .comment, .string, .string]),
                r(#"@[A-Za-z_][A-Za-z0-9_]*|#[A-Za-z]+"#, .keyword),
                r(words("true false nil self Self super"), .constant),
                r(words("associatedtype class deinit enum extension fileprivate func import init inout internal let open operator private protocol public rethrows static struct subscript typealias var break case catch continue default defer do else fallthrough for guard if in repeat return throw switch where while as Any await is throws try async actor some any final lazy override mutating nonmutating required convenience weak unowned indirect get set willSet didSet"), .keyword),
                r(number, .number), r(typeName, .type), r(call, .function),
            ]
        case .javascript, .typescript:
            var kw = "as async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static switch throw try typeof var void while with yield"
            if l == .typescript { kw += " abstract any boolean declare enum implements interface keyof namespace never number private protected public readonly string symbol type unknown is infer satisfies" }
            return [
                lex("(\(blockComment))|(//[^\\n]*)|(\(dq))|(\(sq))|(`(?:\\\\.|[^`\\\\])*`)", [.comment, .comment, .string, .string, .string]),
                r(words("true false null undefined NaN Infinity this super"), .constant),
                r(words(kw), .keyword),
                r(number, .number), r(typeName, .type), r(call, .function),
            ]
        case .json:
            return [
                lex("(\(blockComment))|(//[^\\n]*)|(\(dq)(?=\\s*:))|(\(dq))", [.comment, .comment, .key, .string]),
                r(#"\b(?:true|false|null)\b"#, .constant),
                r(#"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, .number),
            ]
        case .markdown:
            return [
                lex("(```[\\s\\S]*?(?:```|\\z))|(~~~[\\s\\S]*?(?:~~~|\\z))|(`[^`\\n]+`)|(<!--[\\s\\S]*?(?:-->|\\z))", [.string, .string, .string, .comment]),
                r(#"^#{1,6}[ \t].*$"#, .heading, [.anchorsMatchLines]),
                r(#"^>.*$"#, .comment, [.anchorsMatchLines]),
                r(#"!?\[[^\]\n]*\]\([^)\n]*\)|<https?://[^>\s]+>|https?://[^\s)>\]]+"#, .link),
                r(#"\*\*[^*\n]+\*\*|__[^_\n]+__"#, .emphasis),
                r(#"(?<![*\w])\*[^*\s][^*\n]*\*(?!\*)"#, .emphasis),
                r(#"^[ \t]*(?:[-*+]|\d+[.)])(?=[ \t])"#, .keyword, [.anchorsMatchLines]),
                r(#"\[[ xX]\]"#, .constant),
            ]
        case .yaml:
            return [
                lex("(\(dq))|('(?:[^'\\n]|'')*')|((?<![^\\s])#[^\\n]*)", [.string, .string, .comment]),
                r(#"^[ \t]*(?:-[ \t]+)?([A-Za-z0-9_.\-/]+)(?=[ \t]*:(?:\s|$))"#, .key, group: 1, [.anchorsMatchLines]),
                r(#"^(?:---|\.\.\.)"#, .keyword, [.anchorsMatchLines]),
                r(#"[&*][A-Za-z0-9_-]+"#, .type),
                r(#"\b(?:true|false|null|yes|no|on|off)\b|~"#, .constant),
                r(number, .number),
            ]
        case .shell:
            return [
                lex("(^#![^\\n]*)|((?<![\\w$\\\\#])#[^\\n]*)|(\"(?:\\\\.|[^\"\\\\])*\")|('[^']*')", [.comment, .comment, .string, .string], [.anchorsMatchLines]),
                r(#"\$(?:\{[^}\n]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@#?$!*-])"#, .constant),
                r(words("if then else elif fi for while until do done case esac function in return export local readonly set unset source alias exit break continue select time"), .keyword),
                r(number, .number),
            ]
        case .python:
            return [
                lex("(#[^\\n]*)|(\"\"\"[\\s\\S]*?(?:\"\"\"|\\z))|('''[\\s\\S]*?(?:'''|\\z))|(\(dq))|(\(sq))", [.comment, .string, .string, .string, .string]),
                r(#"@[A-Za-z_][A-Za-z0-9_.]*"#, .keyword),
                r(words("True False None self cls"), .constant),
                r(words("and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case"), .keyword),
                r(number, .number), r(typeName, .type), r(call, .function),
            ]
        case .go:
            return [
                lex("(\(blockComment))|(//[^\\n]*)|(\(dq))|(`[^`]*`)|(\(sq))", [.comment, .comment, .string, .string, .string]),
                r(words("true false nil iota"), .constant),
                r(words("break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var"), .keyword),
                r(number, .number), r(typeName, .type), r(call, .function),
            ]
        case .csharp:
            return [
                lex("(\(blockComment))|(//[^\\n]*)|(@\"(?:[^\"]|\"\")*\")|(\(dq))|('(?:\\\\.|[^'\\\\\\n])+')", [.comment, .comment, .string, .string, .string]),
                r(words("true false null this base"), .constant),
                r(words("abstract as async await bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new object operator out override params private protected public readonly ref return sbyte sealed short sizeof static string struct switch throw try typeof uint ulong unchecked unsafe ushort using var virtual void volatile while record init get set where yield"), .keyword),
                r(number, .number), r(typeName, .type), r(#"\b[A-Za-z_][A-Za-z0-9_]*(?=\()"#, .function),
            ]
        case .css:
            return [
                lex("(\(blockComment))|(\(dq))|(\(sq))", [.comment, .string, .string]),
                r(#"@[A-Za-z-]+"#, .keyword),
                r(#"#[0-9a-fA-F]{3,8}\b"#, .number),
                r(#"[A-Za-z-]+(?=\s*:)"#, .key),
                r(#"-?\d*\.?\d+(?:px|em|rem|%|vh|vw|s|ms|deg|fr)?\b"#, .number),
                r(#"[.#][A-Za-z_-][\w-]*"#, .type),
            ]
        case .html:
            return [
                lex("(<!--[\\s\\S]*?(?:-->|\\z))", [.comment]),
                r(#"(?<==)\s*(?:"[^"]*"|'[^']*')"#, .string),
                r(#"</?[A-Za-z][\w:.-]*"#, .keyword),
                r(#"[A-Za-z_:][\w:.-]*(?==)"#, .key),
                r(#"&[A-Za-z#0-9]+;"#, .constant),
            ]
        case .sql:
            return [
                lex("(--[^\\n]*)|(\(blockComment))|('(?:[^']|'')*')|(\"[^\"]*\")", [.comment, .comment, .string, .string]),
                r(words("select from where and or not null is in like between join inner left right outer full cross on as group by order having limit offset insert into values update set delete create alter drop table index view database primary key foreign references unique default constraint distinct union all case when then else end exists with returning"), .keyword, [.caseInsensitive]),
                r(number, .number),
                r(#"\b[a-zA-Z_][A-Za-z0-9_]*(?=\()"#, .function),
            ]
        }
    }
}
