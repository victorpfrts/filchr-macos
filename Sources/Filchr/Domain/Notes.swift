import Foundation

/// Uma nota temporária. O texto é o conteúdo; o resto é a vida dela: quando expira, se está fixada, quem a criou e se está na lixeira.
struct Note: Identifiable, Codable, Equatable {
    var id: String
    var text: String
    var createdAt: Date
    var updatedAt: Date
    var expiresAt: Date?          // nil = nunca expira (fixada, ou o prazo padrão está em "nunca")
    var pinned = false
    var origin: String?           // nil = você; "Claude Code" etc. = criada por um agente
    var deletedAt: Date?          // preenchido = está em "Apagadas recentemente"

    var isTrashed: Bool { deletedAt != nil }
    var isFromAgent: Bool { origin != nil }

    /// A primeira linha com texto, para a lista.
    var title: String {
        let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Nota vazia"
        return line.count > 90 ? String(line.prefix(90)) + "…" : line
    }

    /// O que sobra depois da primeira linha, para uma prévia de uma linha.
    var preview: String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.dropFirst().first.map { String($0.prefix(120)) } ?? ""
    }
}

/// Quanto tempo as notas vivem. Vem dos Ajustes.
struct NotesPolicy: Equatable {
    var defaultExpiry: TimeInterval?       // nil = nunca
    var trashRetention: TimeInterval

    static let standard = NotesPolicy(defaultExpiry: 7 * 86_400, trashRetention: 7 * 86_400)

    init(defaultExpiry: TimeInterval?, trashRetention: TimeInterval) {
        self.defaultExpiry = defaultExpiry; self.trashRetention = trashRetention
    }

    init(_ s: LayoutSettings) {
        self.init(defaultExpiry: s.notesDefaultExpiryDays > 0 ? Double(s.notesDefaultExpiryDays) * 86_400 : nil,
                  trashRetention: Double(max(s.notesTrashDays, 1)) * 86_400)
    }
}

/// O que um `sweep` fez.
struct NotesSweep: Equatable {
    var expired = 0     // foram para a lixeira por vencer
    var purged = 0      // saíram da lixeira de vez
    var isEmpty: Bool { expired == 0 && purged == 0 }
}

/// Guarda as notas em arquivos (um JSON por nota, em `~/.filchr/notes`). Só o app escreve. Notas expiradas vão para a lixeira
/// e só saem de vez depois do prazo da lixeira (exclusão em duas etapas). O `sweep` é seguro de repetir.
@MainActor
final class NoteStore: ObservableObject {
    @Published private(set) var notes: [Note] = []

    var policy: NotesPolicy
    private let dir: URL
    private let now: () -> Date
    private let fm = FileManager.default

    init(dir: URL = HookCommand.dir.appendingPathComponent("notes"), policy: NotesPolicy = .standard, now: @escaping () -> Date = { Date() }) {
        self.dir = dir; self.policy = policy; self.now = now
        reload()
    }

    // MARK: leitura

    /// Notas ativas: fixadas primeiro, depois as mais recentes.
    var active: [Note] {
        notes.filter { !$0.isTrashed }.sorted { $0.pinned != $1.pinned ? $0.pinned : $0.updatedAt > $1.updatedAt }
    }

    var trashed: [Note] { notes.filter(\.isTrashed).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) } }

    /// Notas que vencem nas próximas `window` segundos (para um selo discreto na lista).
    func expiringSoon(within window: TimeInterval = 86_400) -> [Note] {
        let t = now()
        return active.filter { !$0.pinned && ($0.expiresAt.map { $0 > t && $0.timeIntervalSince(t) <= window } ?? false) }
    }

    func note(_ id: String) -> Note? { notes.first { $0.id == id } }

    // MARK: escrita

    @discardableResult
    func create(text: String, origin: String? = nil, pinned: Bool = false) -> Note {
        let t = now()
        let note = Note(id: UUID().uuidString, text: text, createdAt: t, updatedAt: t,
                        expiresAt: pinned ? nil : policy.defaultExpiry.map { t.addingTimeInterval($0) }, pinned: pinned, origin: origin)
        save(note)
        return note
    }

    /// Para pedidos de um agente: se ele repetir a mesma nota logo depois (ex.: a chamada anterior expirou), devolve a que já existe.
    func createFromAgent(text: String, origin: String, dedupeWindow: TimeInterval = 120) -> (note: Note, wasDuplicate: Bool) {
        let t = now()
        if let same = notes.first(where: { !$0.isTrashed && $0.origin == origin && $0.text == text && t.timeIntervalSince($0.createdAt) <= dedupeWindow }) {
            return (same, true)
        }
        return (create(text: text, origin: origin), false)
    }

    func update(_ id: String, text: String) {
        guard var n = note(id), n.text != text else { return }
        n.text = text; n.updatedAt = now(); save(n)
    }

    /// Fixar tira o prazo; desafixar devolve o prazo padrão, contado a partir de agora.
    func setPinned(_ id: String, _ on: Bool) {
        guard var n = note(id), n.pinned != on else { return }
        n.pinned = on
        n.expiresAt = on ? nil : policy.defaultExpiry.map { now().addingTimeInterval($0) }
        n.updatedAt = now(); save(n)
    }

    /// Prazo só desta nota (menu ⋯). Nota fixada não tem prazo: para nunca expirar, fixe.
    func setExpiry(_ id: String, in interval: TimeInterval) {
        guard var n = note(id), !n.pinned else { return }
        n.expiresAt = now().addingTimeInterval(interval); n.updatedAt = now(); save(n)
    }

    func trash(_ id: String) {
        guard var n = note(id), !n.isTrashed else { return }
        n.deletedAt = now(); save(n)
    }

    func restore(_ id: String) {
        guard var n = note(id), n.isTrashed else { return }
        n.deletedAt = nil
        n.expiresAt = n.pinned ? nil : policy.defaultExpiry.map { now().addingTimeInterval($0) }   // volta com o prazo cheio
        n.updatedAt = now(); save(n)
    }

    func deleteForever(_ id: String) {
        try? fm.removeItem(at: file(id)); notes.removeAll { $0.id == id }
    }

    func emptyTrash() { trashed.forEach { deleteForever($0.id) } }

    /// Aplica o prazo das notas e o da lixeira. Repetir não muda nada.
    @discardableResult
    func sweep() -> NotesSweep {
        let t = now()
        var result = NotesSweep()
        for n in notes {
            if let deleted = n.deletedAt {
                if t.timeIntervalSince(deleted) >= policy.trashRetention { deleteForever(n.id); result.purged += 1 }
            } else if !n.pinned, let exp = n.expiresAt, exp <= t {
                var m = n; m.deletedAt = t; save(m); result.expired += 1
            }
        }
        return result
    }

    /// Lê de novo do disco (o app abre, ou alguém mexeu nos arquivos). Arquivos ilegíveis são ignorados.
    func reload() {
        let dec = Self.decoder
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        notes = files.filter { $0.pathExtension == "json" }.compactMap { (try? Data(contentsOf: $0)).flatMap { try? dec.decode(Note.self, from: $0) } }
    }

    // MARK: disco

    private func file(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }

    private func save(_ note: Note) {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(note) { try? data.write(to: file(note.id), options: .atomic) }
        if let i = notes.firstIndex(where: { $0.id == note.id }) { notes[i] = note } else { notes.append(note) }
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
