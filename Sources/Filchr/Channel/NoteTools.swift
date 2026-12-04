import Foundation

/// As ferramentas de notas que o Claude enxerga pelo servidor MCP (`Filchr channel`) e o lado do app que as atende.
/// O servidor só enfileira o pedido (ver `ToolRequestQueue`); quem mexe nas notas é o app, o único escritor.
@MainActor
enum NoteTools {
    nonisolated static let createName = "criar_nota"
    nonisolated static let listName = "listar_notas"
    nonisolated static let origin = "Claude Code"

    /// Definições entregues ao Claude em `tools/list`.
    nonisolated static let definitions: [MCPChannelHandler.Tool] = [
        .init(name: createName,
              description: "Cria uma nota temporária no app Filchr do usuário. Use para guardar algo que ele pediu para anotar ou que vale rever depois. A nota expira sozinha, a menos que o usuário a fixe.",
              properties: ["texto": "Texto da nota. A primeira linha vira o título."], required: ["texto"]),
        .init(name: listName,
              description: "Lista as notas ativas do usuário no Filchr (id, título e idade), das mais relevantes para as mais antigas.",
              properties: [:], required: []),
    ]

    /// Atende os pedidos no app, com o `NoteStore` real.
    static func handlers(store: NoteStore) -> [String: ToolRequestInbox.Handler] {
        [
            createName: { r in
                let texto = (r.args["texto"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !texto.isEmpty else { return ToolResponse(id: r.id, ok: false, text: "Faltou o campo texto.") }
                let (note, duplicate) = store.createFromAgent(text: texto, origin: origin)
                let when = note.expiresAt.map { " Expira em \(Self.days(until: $0, from: Date()))." } ?? ""
                return ToolResponse(id: r.id, ok: true,
                                    text: duplicate ? "Essa nota já existe (id \(note.id.prefix(8))); não criei outra." : "Nota criada no Filchr (id \(note.id.prefix(8))).\(when)")
            },
            listName: { r in
                let active = store.active.prefix(20)
                guard !active.isEmpty else { return ToolResponse(id: r.id, ok: true, text: "Não há notas ativas.") }
                let lines = active.map { n in "\(n.id.prefix(8)) · \(n.pinned ? "fixada · " : "")\(n.title)" }
                return ToolResponse(id: r.id, ok: true, text: lines.joined(separator: "\n"))
            },
        ]
    }

    nonisolated static func days(until date: Date, from now: Date) -> String {
        let d = Int((date.timeIntervalSince(now) / 86_400).rounded())
        return d <= 0 ? "hoje" : d == 1 ? "1 dia" : "\(d) dias"
    }
}
