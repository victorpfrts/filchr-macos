import SwiftUI

/// Conversa da sessão dentro do notch, só leitura, com aparência de terminal.
/// Lê o transcript que o Claude grava; aprovar/negar continuam com ícones, dentro da própria conversa.
struct ConversationView: View {
    @ObservedObject var store: SessionStore
    let session: AgentSession
    let notch: NotchMetrics
    /// Na tela cheia a conversa ocupa o espaço que sobra (sem a faixa do notch, que o topo da tela cheia já tem).
    var embedded = false
    /// Abre a tela cheia já com esta sessão escolhida (só na pílula: na tela cheia a conversa já está nela).
    var onFullscreen: (() -> Void)?
    /// Conversa antiga (histórico): só leitura, com o botão de retomar no lugar do campo de texto. nil = sessão viva.
    var onResume: (() -> Void)?
    private var isHistory: Bool { onResume != nil }
    @Environment(\.layout) private var layout
    @StateObject private var tail: TranscriptTail
    @State private var draft = ""
    /// O que você acabou de enviar e ainda não apareceu no arquivo da conversa: é mostrado na hora, como "enviando…".
    @State private var sentPending: [PendingSend] = []
    @State private var sending = false
    @State private var note: (text: String, isError: Bool)?
    @State private var targetTitle: String?
    @FocusState private var focused: Bool

    init(store: SessionStore, session: AgentSession, notch: NotchMetrics, embedded: Bool = false, onFullscreen: (() -> Void)? = nil, onResume: (() -> Void)? = nil) {
        self.onFullscreen = onFullscreen; self.onResume = onResume
        self.store = store
        self.session = session
        self.notch = notch
        self.embedded = embedded
        _tail = StateObject(wrappedValue: TranscriptTail(path: session.transcript))
    }

    var body: some View {
        if embedded { embeddedBody } else { pillBody }
    }

    private var embeddedBody: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ClaudeMark(size: 15)
                Text(session.project).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text("de fora").font(.system(size: Typo.caption, weight: .medium)).foregroundStyle(Color.ink2)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
                    .help("Sessão aberta fora do Filchr")
                Spacer()
                StatusBadge(status: session.status)
                TerminalIconButton(session: session, tint: .claude)
            }
            .frame(height: 30).padding(.horizontal, 14).padding(.top, 6)
            HandoffBanner(session: session).padding(.horizontal, 14)
            log.frame(maxHeight: .infinity).padding(.horizontal, 14)
            footer.frame(height: NotchLayout.convFooter + (store.pastedImages.isEmpty ? 0 : NotchLayout.attachTray))
        }
    }

    private var pillBody: some View {
        VStack(spacing: 0) {
            header.frame(height: notch.height)                 // faixa do notch físico: seta e projeto | status e terminal
            Spacer().frame(height: NotchLayout.convGap)
            HandoffBanner(session: session).padding(.horizontal, NotchLayout.edge)
            log.frame(height: layout.convLog - (HandoffBanner.isVisible(for: session) ? HandoffBanner.height : 0)).padding(.horizontal, NotchLayout.edge)          // a faixa toma o lugar de uma parte do log: a conversa mantém a altura
            footer.frame(height: NotchLayout.convFooter + (store.pastedImages.isEmpty ? 0 : NotchLayout.attachTray))
        }
    }

    /// O miolo é o notch físico; cada lateral fica entre ele e a borda da pílula.
    private var header: some View {
        let wingW = (layout.conversationWidth - notch.width) / 2
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left", tint: .white.opacity(0.75), label: "Voltar à lista") { store.back() }
                ClaudeMark(size: 15)
                Text(session.project).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.tail)
            }
            .padding(.leading, NotchLayout.edge - 4).frame(width: wingW, alignment: .leading)
            Spacer(minLength: 0)
            // Cabe o selo com texto; se a asa for estreita (ex.: "Precisa de você"), ele vira só o ponto colorido.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { statusView(compact: false); headerButtons }
                HStack(spacing: 6) { statusView(compact: true); headerButtons }
            }
            .padding(.trailing, NotchLayout.edge - 3).frame(width: wingW, alignment: .trailing)
        }
    }

    @ViewBuilder private func statusView(compact: Bool) -> some View {
        if isHistory { Text("Histórico").font(.system(size: Typo.meta, weight: .medium)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1) }
        else { StatusBadge(status: session.status, compact: compact) }
    }

    /// Botões da direita do cabeçalho: terminal e, na ponta, a engrenagem dos Ajustes.
    private var headerButtons: some View {
        HStack(spacing: 6) {
            if !isHistory { TerminalIconButton(session: session, tint: .claude) }
            if let onFullscreen { IconButton(symbol: "arrow.up.left.and.arrow.down.right", tint: .white.opacity(0.75), label: "Tela cheia", action: onFullscreen) }
            SettingsGearButton(store: store)
        }
    }

    /// A conversa fica sobre o fundo do tema do terminal (a pílula já o pinta, na tela cheia e aberta), para os dois terem a mesma cor.
    static func logBackground(embedded: Bool) -> Color { .clear }

    /// Sem o arquivo da conversa não há o que rolar: o espaço vira um estado vazio com a ação principal no centro.
    private var noTranscript: Bool { tail.lines.isEmpty && tail.fileMissing && undelivered.isEmpty && session.status != .waitingApproval }

    @ViewBuilder private var log: some View {
        if noTranscript { missingTranscript } else { scrollLog }
    }

    private var missingTranscript: some View {
        VStack(spacing: 8) {
            Text("Sem conversa para mostrar").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1)
            Text("Esta sessão não gravou o histórico. Ela continua no terminal de origem.")
                .font(.system(size: Typo.body)).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                StartButton(title: "Abrir no terminal", keys: "", primary: true) { TerminalOpener.focus(session) }
                if HandoffFlow.menuItems(for: session) != nil {
                    Menu { HandoffMenu(session: session) } label: {
                        Text("Continuar no Filchr…").font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(Color.ink1)
                            .padding(.horizontal, 12).frame(height: 28).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            .padding(.top, 4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var scrollLog: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(tail.lines) { LineView(line: $0) }
                    ForEach(undelivered) { p in
                        LineView(line: ConvLine(id: "p-\(p.id)", kind: .user, text: p.text, queued: true), pendingLabel: "enviando…")
                    }
                    if tail.lines.isEmpty {
                        Text(tail.fileMissing ? "Esta sessão não gravou o histórico." : "Sem mensagens ainda…")
                            .foregroundStyle(.white.opacity(Ink.tertiary))
                    }
                    liveRow
                    Color.clear.frame(height: 1).id("end")
                }
                .font(.system(size: Typo.body, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .background(Self.logBackground(embedded: embedded), in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))      // a mesma moldura do terminal
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: tail.lines) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.status) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    /// O que está acontecendo agora: pedido de permissão, ou "trabalhando".
    @ViewBuilder private var liveRow: some View {
        if session.status == .waitingApproval {
            HStack(spacing: 10) {
                Text((session.manual ? "Responda no terminal" : "⚠ " + session.detail + " pede permissão"))
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                if session.manual {
                    TerminalIconButton(session: session, tint: .claude)
                } else {
                    IconButton(symbol: "xmark", tint: .bad, label: "Negar") { store.decide(session.id, approve: false) }
                    IconButton(symbol: "checkmark", tint: .ok, label: "Aprovar") { store.decide(session.id, approve: true) }
                }
            }
            .padding(.leading, 8).padding(.trailing, 4).padding(.vertical, 3)
            .background(Color.claude.opacity(0.16), in: RoundedRectangle(cornerRadius: Radius.card))
        } else if session.status == .working {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("✳ Trabalhando… (\(SessionRow.elapsed(ctx.date.timeIntervalSince(session.startedAt))))").foregroundStyle(Color.claude)
            }
        } else if session.status == .done {
            Text("✓ Concluído").foregroundStyle(Color.ok)
        }
    }

    private var historyFooter: some View {
        HStack(spacing: 8) {
            Text("conversa de \(session.updatedAt.formatted(date: .abbreviated, time: .shortened)) · somente leitura").foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            Spacer()
            Button { onResume?() } label: {
                Text("Retomar no terminal").font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(.black).padding(.horizontal, 12).frame(height: 26)
                    .background(Color.white, in: Capsule())
            }.buttonStyle(.plain).pointerCursor().help("Abre um terminal do Filchr na pasta e roda claude --resume")
        }
        .font(.system(size: Typo.meta)).padding(.horizontal, NotchLayout.edge).padding(.bottom, 7)
        .frame(height: NotchLayout.convFooter, alignment: .bottom)
    }

    @ViewBuilder private var footer: some View {
        if isHistory { historyFooter } else { liveFooter }
    }

    private var liveFooter: some View {
        Group {
            if MessageRouter.route(for: session) != nil { composer } else { readOnlyFooter }
        }
        .padding(.bottom, 7)
        .frame(height: NotchLayout.convFooter + (store.pastedImages.isEmpty ? 0 : NotchLayout.attachTray), alignment: .bottom)
        .zIndex(1)                               // campo com várias linhas cresce para cima, por cima da conversa
        .task { targetTitle = await TerminalSender.title(of: session) }
        .onChange(of: focused) { _, on in store.setFieldFocused(on) }
        .onDisappear { store.setFieldFocused(false) }
    }

    private var readOnlyFooter: some View {
        HStack(spacing: 6) {
            if session.status != .done { Text("● ao vivo").foregroundStyle(Color.ok) }
            Text("somente leitura, responda no terminal").foregroundStyle(.white.opacity(Ink.tertiary))
            Spacer()
            TerminalIconButton(session: session, tint: .claude)
        }
        .font(.system(size: Typo.meta))
        .padding(.horizontal, NotchLayout.edge)
    }

    /// Campo de texto: o que você escreve vai para a aba do terminal como se tivesse digitado lá.
    private var fieldShape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.panel, style: .continuous) }

    private var composer: some View {
        let route = MessageRouter.route(for: session)
        let canType = MessageRouter.canTypeNow(session)
        return VStack(alignment: .leading, spacing: 5) {
            if !store.pastedImages.isEmpty {         // miniaturas ACIMA do campo; a pílula cresce para caber
                ImageTray(images: store.pastedImages, remove: store.removeImage, removeAll: store.clearImages)
                    .frame(height: NotchLayout.attachTray - 5)
            }
            HStack(spacing: 8) {
                // Cresce até 4 linhas, para cima (sobre a conversa), sem mexer no tamanho da pílula.
                // Enter envia; Shift+Enter quebra a linha, como no campo do Orca.
                TextField(placeholder(canType), text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.plain).font(.system(size: Typo.body)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.black, in: fieldShape)
                    .background(.white.opacity(0.08), in: fieldShape)
                    .overlay(fieldShape.stroke(store.isTyping ? Color.white.opacity(0.26) : .white.opacity(0.1), lineWidth: 1))
                    .focused($focused)
                    .disabled(!canType)      // não desliga durante o envio: o campo perderia o foco a cada mensagem
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) { draft += "\n" } else { submit() }
                        return .handled
                    }
                    .onExitCommand {           // Esc: fecha e devolve o teclado ao terminal
                        focused = false
                        store.collapse()
                        if !session.termApp.isEmpty { TerminalOpener.activate(bundleID: session.termApp) }
                    }
                if route == .orca || route == .embedded {           // interromper = tecla Esc: só por teclas; o canal não tem como
                IconButton(symbol: "stop.fill", tint: .white.opacity(session.status == .working ? 0.75 : 0.25), label: "Interromper (Esc)") {
                    guard session.status == .working else { return }
                    Task { note = await MessageRouter.interrupt(session).noteFor("interrompido") }
                }
                }
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(sendEnabled ? Color(red: 0.1, green: 0.05, blue: 0.03) : Color.white.opacity(0.6))
                        .frame(width: 26, height: 26).background(sendEnabled ? Color.claude : Color.white.opacity(0.16), in: Circle())
                        .padding(2).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!sendEnabled).help("Enviar").accessibilityLabel("Enviar")
            }
            Text(note?.text ?? store.attachNotice ?? targetLabel(route))
                .font(.system(size: Typo.meta)).monospacedDigit()
                .foregroundStyle(note.map { $0.isError ? Color.bad : Color.ok } ?? (store.attachNotice != nil ? Color.bad : .white.opacity(Ink.tertiary)))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, NotchLayout.edge)
    }

    private func placeholder(_ canType: Bool) -> String {
        if !canType { return "Responda o pedido acima primeiro" }
        switch store.pastedImages.count {
        case 0: return "Escreva para o Claude…"
        case 1: return "Legenda para a imagem (opcional)…"
        default: return "Legenda para as imagens (opcional)…"
        }
    }

    private var sendEnabled: Bool {
        MessageRouter.canTypeNow(session) && !sending && (ChannelSender.clean(draft) != nil || !store.pastedImages.isEmpty)
    }

    private func targetLabel(_ route: MessageRoute?) -> String {
        switch route {
        case .channel?: return "enviando pelo canal do Filchr (funciona em qualquer terminal)"
        case .embedded?: return "enviando para o terminal do Filchr"
        case .orca?: return "enviando para: Orca" + (targetTitle.map { " · aba “\($0)”" } ?? "")
        case nil: return ""
        }
    }

    /// Enviadas que ainda não constam no arquivo (nem como "na fila" nem como mensagem processada).
    private var undelivered: [PendingSend] {
        let known = Set(tail.lines.filter { $0.kind == .user }.map { TranscriptTail.normalized($0.text) })
        return sentPending.filter { !known.contains(TranscriptTail.normalized($0.text)) && Date().timeIntervalSince($0.at) < 30 }
    }

    /// Mostra a mensagem na hora e limpa o campo; se o envio falhar, devolve o que você escreveu.
    private func submit() {
        guard sendEnabled else { return }
        let images = store.pastedImages
        let raw = draft
        let text = images.isEmpty ? raw : ImageMessage.compose(caption: raw, imagePaths: images.map(\.path))
        let entry = PendingSend(id: UUID(), text: text.trimmingCharacters(in: .whitespacesAndNewlines), at: .now)
        sentPending.append(entry)
        draft = ""; store.clearImages()
        sending = true
        Task {
            let r = await MessageRouter.send(text, to: session)
            sending = false
            switch r {
            case .success, .failure(.unconfirmed): break      // sem confirmação ainda pode ter chegado: não devolve (evita duplicar)
            case .failure:
                sentPending.removeAll { $0.id == entry.id }
                draft = raw; images.forEach { store.attachImage($0) }
            }
            note = r.noteFor("enviado ✓")
            try? await Task.sleep(for: .seconds(2.5))
            note = nil
        }
    }
}

/// Mensagem enviada por este campo, à espera de aparecer no arquivo da conversa.
struct PendingSend: Identifiable, Equatable {
    let id: UUID
    let text: String
    let at: Date
}

private extension Result where Success == Void, Failure == TerminalSender.Failure {
    func noteFor(_ ok: String) -> (text: String, isError: Bool) {
        switch self {
        case .success: return (ok, false)
        case .failure(.unavailable): return ("este terminal não aceita texto do notch", true)
        case .failure(.empty): return ("nada para enviar", true)
        case .failure(.rejected): return ("não consegui enviar: o terminal recusou ou não existe mais", true)
        case .failure(.unconfirmed): return ("enviado, mas o Claude não confirmou o recebimento", true)
        }
    }
}

struct LineView: View {
    let line: ConvLine
    var pendingLabel: String = "na fila"

    /// Markdown do Claude: negrito, itálico e código em linha; títulos (#) viram negrito.
    static func styled(_ text: String) -> AttributedString {
        let prepared = text.split(separator: "\n", omittingEmptySubsequences: false).map { l -> String in
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#") else { return String(l) }
            return "**" + t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces) + "**"
        }.joined(separator: "\n")
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: prepared, options: opts)) ?? AttributedString(text)
    }

    var body: some View {
        switch line.kind {
        case .user:
            HStack(alignment: .top, spacing: 6) {
                Text("❯").foregroundStyle(Color.claude)
                Text(line.text).foregroundStyle(.white)
                if line.queued {         // já enviada, mas o Claude ainda não a processou
                    Spacer(minLength: 6)
                    Text(pendingLabel).font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary))
                }
            }
            .opacity(line.queued ? 0.7 : 1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
        case .assistant:
            Text(Self.styled(line.text)).foregroundStyle(.white.opacity(Ink.primary)).padding(.leading, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            HStack(alignment: .top, spacing: 6) {
                Text("●").foregroundStyle(Color.ok)
                (Text(line.name).fontWeight(.medium).foregroundColor(.white) + Text(line.text.isEmpty ? "" : "(\(line.text))").foregroundColor(.white.opacity(Ink.secondary)))
                    .lineLimit(3)
            }
        case .result:
            HStack(alignment: .top, spacing: 6) {
                Text("⎿")
                Text(line.text).lineLimit(2)
            }
            .foregroundStyle(.white.opacity(Ink.tertiary)).padding(.leading, 14)
        }
    }
}

struct StatusBadge: View {
    let status: AgentStatus
    var compact = false          // só o ponto colorido (asa estreita)
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            if !compact { Text(label).font(.system(size: Typo.meta, weight: .semibold)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, compact ? 8 : 9).padding(.vertical, compact ? 6 : 3)
        .background(.white.opacity(0.1), in: Capsule())
        .accessibilityLabel(label)
        .help(label)
    }
    private var color: Color {
        switch status { case .working: .info; case .waitingApproval: .claude; case .done: .ok; case .error: .bad }
    }
    private var label: String {
        switch status { case .working: "Trabalhando"; case .waitingApproval: "Precisa de você"; case .done: "Concluído"; case .error: "Erro" }
    }
}

/// Fileira de miniaturas das imagens anexadas: cada uma com o seu ✕, e "Remover todas" à direita.
struct ImageTray: View {
    let images: [PastedImage]
    let remove: (String) -> Void
    let removeAll: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            // Com até 5 imagens as miniaturas cabem lado a lado; só rola se a pílula estiver estreita.
            ViewThatFits(in: .horizontal) {
                thumbs
                ScrollView(.horizontal, showsIndicators: false) { thumbs }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(images.count == 1 ? "1 imagem" : "\(images.count) imagens").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.primary))
                Text("vão como arquivos na mensagem").font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary))
                Button("Remover todas", action: removeAll).buttonStyle(.plain).font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.secondary))
            }
            .frame(width: 168, alignment: .leading)
        }
    }

    private var thumbs: some View {
        HStack(spacing: 10) {
            ForEach(images, id: \.path) { image in
                Thumb(image: image).overlay(alignment: .topTrailing) {
                    Button { remove(image.path) } label: {
                        Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.white.opacity(0.85))
                            .frame(width: 16, height: 16).background(Color.black, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain).help("Remover esta imagem").accessibilityLabel("Remover esta imagem")
                    .offset(x: 6, y: -6)
                }
            }
        }
        .padding(.top, 8).padding(.leading, 2).padding(.trailing, 8)
    }
}

struct Thumb: View {
    let image: PastedImage
    var body: some View {
        Group {
            if let data = image.thumbnail, let ns = NSImage(data: data) {
                Image(nsImage: ns).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 60, height: 36).clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(.white.opacity(0.14), lineWidth: 1))
    }
}
