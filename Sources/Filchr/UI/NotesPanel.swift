import SwiftUI

enum NotesPanelMode: Equatable {
    case list
    case editor(String?)      // nil = nota nova, que só é criada quando você escreve algo
    case trash
}

/// O módulo de Notas dentro da pílula: lista, editor e "Apagadas recentemente".
struct NotesPanel: View {
    @ObservedObject var notes: NoteStore
    @ObservedObject var store: SessionStore
    private let shell: ShellState?                           // para "Nova conversa em…" (pastas de Projetos e o terminal do Filchr)
    @ObservedObject private var ui: NotesUIState           // o modo mora na casca: o tamanho da pílula depende dele
    private var mode: NotesPanelMode { get { ui.mode } nonmutating set { ui.mode = newValue } }

    @MainActor init(notes: NoteStore, store: SessionStore, start: NotesPanelMode? = nil, ui: NotesUIState? = nil, shell: ShellState? = nil) {
        let state = ui ?? NotesUIState()
        self.notes = notes; self.store = store; self.ui = state; self.shell = shell
        if let start { state.mode = start }
    }

    var body: some View {
        Group {
            switch mode {
            case .list: NotesList(notes: notes, open: { mode = .editor($0) }, openTrash: { mode = .trash })
            case .editor(let id): NoteEditor(notes: notes, store: store, shell: shell, id: id, close: { mode = .list })
            case .trash: NotesTrash(notes: notes, close: { mode = .list })
            }
        }
        .onExitCommand { if mode == .list { store.collapse() } else { mode = .list } }
    }
}

/// Rolagem só quando há mais itens que linhas visíveis.
struct ScrollOnlyIfNeeded<Content: View>: View {
    let count: Int
    var limit = 4
    @ViewBuilder var content: Content
    var body: some View {
        if count > limit { ScrollView { content } } else { VStack(spacing: 0) { content; Spacer(minLength: 0) } }
    }
}

// MARK: lista

private struct NotesList: View {
    @ObservedObject var notes: NoteStore
    let open: (String?) -> Void
    let openTrash: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(notes.active.isEmpty ? "NOTAS" : "NOTAS · \(notes.active.count)")
                    .font(.system(size: Typo.meta, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                Spacer()
                TextActionButton(title: "+ Nova", prominent: true) { open(nil) }
            }
            .frame(height: 26)
            if notes.active.isEmpty {
                VStack(spacing: 4) {
                    Text("Nenhuma nota ainda").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary))
                    Text("Crie uma ou peça ao Claude.").font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    // Só rola quando passa de quatro: com poucas notas a lista fica parada (e sem barra de rolagem à toa).
                    ScrollOnlyIfNeeded(count: notes.active.count) {
                        VStack(spacing: 6) { ForEach(notes.active) { NoteRow(note: $0, now: ctx.date, notes: notes, open: open) } }
                    }
                }
            }
            if !notes.trashed.isEmpty {
                Button(action: openTrash) {
                    HStack {
                        Text("Apagadas recentemente · \(notes.trashed.count)").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.4))
                    }
                    .frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor()
            }
        }
    }
}

private struct NoteRow: View {
    let note: Note
    let now: Date
    @ObservedObject var notes: NoteStore
    let open: (String?) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if note.pinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(NoteLabels.subtitle(note, now: now)).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let origin = note.origin { AgentChip(tool: origin) }
            if let badge = NoteLabels.expiryBadge(note, now: now) {
                Text(badge).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
            }
        }
        .padding(.horizontal, 12).frame(height: 46)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
        .contentShape(Rectangle())
        .onTapGesture { open(note.id) }
        .pointerCursor()
        .contextMenu {
            Button(note.pinned ? "Desafixar" : "Fixar") { notes.setPinned(note.id, !note.pinned) }
            Button("Apagar") { notes.trash(note.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(note.title), \(NoteLabels.subtitle(note, now: now))")
    }
}

// MARK: editor

private struct NoteEditor: View {
    @ObservedObject var notes: NoteStore
    @ObservedObject var store: SessionStore
    let shell: ShellState?
    let close: () -> Void

    private let initialText: String
    @State private var handle = NoteTextHandle()    // o texto atual vive no campo nativo (digitação sem atraso); @State para a mesma instância sobreviver a cada redesenho do pai
    @State private var currentID: String?
    @State private var sendNote: (text: String, isError: Bool)?
    @State private var discarded = false            // apagada: o texto que ainda está no campo não pode virar uma nota nova ao sair

    init(notes: NoteStore, store: SessionStore, shell: ShellState?, id: String?, close: @escaping () -> Void) {
        self.notes = notes; self.store = store; self.shell = shell; self.close = close
        _currentID = State(initialValue: id)
        initialText = id.flatMap { notes.note($0)?.text } ?? ""
    }

    private var note: Note? { currentID.flatMap { notes.note($0) } }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: finish) {
                    HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold)); Text("Notas") }
                        .font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.secondary)).frame(height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor().accessibilityLabel("Voltar para as notas")
                Spacer()
                Text("salva sozinha").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
            }
            .frame(height: 26)
            NoteTextEditor(initialText: initialText, handle: handle,
                           onPause: { persist() },
                           onFocusChange: { store.setFieldFocused($0) },
                           onEscape: { finish() })
                .padding(4)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(store.isTyping ? Color.white.opacity(0.26) : .white.opacity(0.1), lineWidth: 1))
                .frame(maxHeight: .infinity)
                .accessibilityLabel("Texto da nota")
            HStack(spacing: 8) {
                Text(sendNote?.text ?? note.map { NoteLabels.expiryLine($0, now: Date()) } ?? "Escreva para criar a nota")
                    .font(.system(size: Typo.meta)).monospacedDigit()
                    .foregroundStyle(sendNote?.isError == true ? Color.bad : .white.opacity(Ink.tertiary)).lineLimit(1)
                Spacer(minLength: 4)
                if let n = note {
                    sendMenu(n)
                    TextActionButton(title: n.pinned ? "Desafixar" : "Fixar") { notes.setPinned(n.id, !n.pinned) }
                    if !n.pinned {
                        Menu {
                            Button("Expirar em 1 hora") { notes.setExpiry(n.id, in: 3_600) }
                            Button("Expirar em 1 dia") { notes.setExpiry(n.id, in: 86_400) }
                            Button("Expirar em 7 dias") { notes.setExpiry(n.id, in: 7 * 86_400) }
                        } label: {
                            Text("⋯").font(.system(size: Typo.title, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 30, height: 24).background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.card))
                        }
                        .menuStyle(.button).buttonStyle(.plain).fixedSize().help("Prazo desta nota").accessibilityLabel("Prazo desta nota")
                    }
                    TextActionButton(title: "Apagar") { notes.trash(n.id); currentID = nil; discarded = true; close() }
                }
            }
            .frame(height: 28)
        }
        .onAppear { shell?.projects?.refresh() }          // as pastas de dentro dos grupos só são lidas ao pedir
        .onDisappear { persist(); store.setFieldFocused(false) }
    }

    /// "Enviar ao Claude": primeiro a conversa nova (as pastas de Projetos); as sessões abertas ficam num submenu, cada uma com o motivo se não puder
    /// receber agora. Sem pastas e sem sessões, o menu diz que não há para onde enviar.
    @ViewBuilder private func sendMenu(_ n: Note) -> some View {
        let sessions = store.ordered
        let projects = shell?.projects?.projects ?? []
        let hasFolders = !NoteSend.folders(in: projects).isEmpty
        Menu {
            if hasFolders {
                Section("Nova conversa com a nota") {
                    folderItems(n, projects)
                    Text("⌥ ao clicar abre no Terminal do macOS")
                }
            }
            if hasFolders && !sessions.isEmpty { Divider() }
            if !sessions.isEmpty {
                Menu("Enviar a uma sessão aberta (\(sessions.count))") {
                    ForEach(sessions) { s in
                        let a = NoteSend.availability(for: s, route: MessageRouter.route(for: s))
                        Button {
                            send(n, to: s)
                        } label: {
                            switch a {
                            case .ready: Text("\(s.tool) · \(s.project)")
                            case .unavailable(let why): Text("\(s.tool) · \(s.project) — \(why)")
                            }
                        }
                        .disabled(!a.isReady)
                    }
                }
            }
            if !hasFolders && sessions.isEmpty { Text("Nenhuma sessão aberta e nenhuma pasta em Projetos") }
        } label: {
            Text("Enviar ao Claude ▾").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 10).padding(.vertical, 5).background(Color.white, in: RoundedRectangle(cornerRadius: Radius.card))
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize().accessibilityLabel("Enviar ao Claude")
    }

    /// As pastas de Projetos como itens do menu; um grupo (pasta-mãe) vira um submenu com as pastas de dentro.
    private func folderItems(_ n: Note, _ projects: [Project]) -> AnyView {
        AnyView(ForEach(projects.filter(\.exists)) { p in
            if p.isGroup {
                Menu(p.name) {
                    Button("Na pasta \(p.name)") { startNew(n, in: p) }
                    if !p.children.isEmpty { Divider() }
                    ForEach(p.children.filter(\.exists)) { c in Button(c.name) { startNew(n, in: c) } }
                }
            } else {
                Button(p.name) { startNew(n, in: p) }
            }
        })
    }

    /// Abre uma conversa nova do Claude na pasta, com a nota como primeira mensagem: no terminal do Filchr ou, com ⌥, no terminal padrão do sistema.
    private func startNew(_ n: Note, in project: Project) {
        persist()
        let text = NoteSend.message(for: notes.note(n.id) ?? n)
        guard NoteSend.fitsAsFirstMessage(text) else {
            flash("nota grande demais para abrir como primeira mensagem (limite \(NoteSend.maxFirstMessage) caracteres)", error: true); return
        }
        if !NSEvent.modifierFlags.contains(.option), let shell {          // padrão: o terminal do Filchr (⌥ abre no terminal do macOS)
            shell.choice = .projects
            shell.openClaude(in: project.path, prompt: text)
            flash("Claude aberto em \(project.name) com a nota ✓", error: false)
            return
        }
        guard let opener = shell?.opener else { flash("abrir terminais não está disponível", error: true); return }
        Task { let r = await opener.openClaude(project, prompt: text); flash(r.text, error: r.isError) }
    }

    private func flash(_ text: String, error: Bool) {
        sendNote = (text, error)
        Task { try? await Task.sleep(for: .seconds(3)); sendNote = nil }
    }

    private func send(_ n: Note, to session: AgentSession) {
        persist()                                // manda o que está na tela, não a versão salva há um instante
        let text = NoteSend.message(for: notes.note(n.id) ?? n)
        Task {
            let r = await MessageRouter.send(text, to: session)
            switch r {
            case .success: sendNote = ("enviado para \(session.project) ✓", false)
            case .failure(.unconfirmed): sendNote = ("enviado, mas o Claude não confirmou o recebimento", true)
            case .failure(.unavailable): sendNote = ("essa sessão não aceita texto do notch", true)
            case .failure(.empty): sendNote = ("nada para enviar", true)
            case .failure(.rejected): sendNote = ("não consegui enviar: o terminal recusou ou não existe mais", true)
            }
            try? await Task.sleep(for: .seconds(3))
            sendNote = nil
        }
    }

    /// Nota nova só nasce quando há texto; nota existente só é atualizada; nota apagada não volta.
    private func persist() {
        let text = handle.text
        switch NotePersistence.action(currentID: currentID, text: text, discarded: discarded) {
        case .update(let id): notes.update(id, text: text)
        case .create: currentID = notes.create(text: text).id
        case .nothing: break
        }
    }

    private func finish() {
        persist()
        if let id = currentID, handle.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { notes.trash(id) }   // nota esvaziada não fica por aí
        close()
    }
}

// MARK: lixeira

private struct NotesTrash: View {
    @ObservedObject var notes: NoteStore
    let close: () -> Void
    @State private var confirmEmpty = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: close) {
                    HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold)); Text("Notas") }
                        .font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.secondary)).frame(height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor().accessibilityLabel("Voltar para as notas")
                Text("Apagadas recentemente").font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary))
                Spacer()
                if !notes.trashed.isEmpty {
                    TextActionButton(title: confirmEmpty ? "Confirmar: apagar de vez" : "Esvaziar") {
                        if confirmEmpty { notes.emptyTrash(); confirmEmpty = false; close() } else { confirmEmpty = true }
                    }
                }
            }
            .frame(height: 26)
            if notes.trashed.isEmpty {
                Text("A lixeira está vazia.").font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    ScrollOnlyIfNeeded(count: notes.trashed.count) {
                        VStack(spacing: 6) {
                            ForEach(notes.trashed) { n in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(n.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1)
                                        Text(NoteLabels.trashLine(n, now: ctx.date, retention: notes.policy.trashRetention))
                                            .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    TextActionButton(title: "Restaurar") { notes.restore(n.id) }
                                }
                                .padding(.horizontal, 12).frame(height: 46)
                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.card))
                                .contextMenu { Button("Apagar de vez") { notes.deleteForever(n.id) } }
                            }
                        }
                    }
                }
            }
        }
    }
}


/// O que fazer com o texto do editor ao salvar. Pura, para testar: o "Apagar" limpa o id da nota, e sem o aviso de que ela foi apagada
/// o salvamento ao sair da tela criava uma nota NOVA com o mesmo texto (a nota apagada "voltava").
enum NotePersistence {
    enum Action: Equatable { case update(String), create, nothing }
    static func action(currentID: String?, text: String, discarded: Bool) -> Action {
        if discarded { return .nothing }
        if let id = currentID { return .update(id) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .nothing : .create
    }
}
