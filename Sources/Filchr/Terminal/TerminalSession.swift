import AppKit
import SwiftTerm

/// O terminal dentro da pílula: ao aparecer pede o teclado para a janela da pílula (que não ativa o app) e avisa quando ganha
/// ou perde o foco, para a pílula não recolher enquanto você digita (o mesmo cuidado do campo das notas).
final class PillTerminalView: LocalProcessTerminalView {
    var onFocusChange: ((Bool) -> Void)?
    private var focusObservation: NSKeyValueObservation?
    private var hadFocus = false

    /// Terminal persistente: o que você digita vai ao ptyd (e não a um processo local) e o tamanho da grade é avisado a ele.
    var remoteInput: ((ArraySlice<UInt8>) -> Void)?
    var onGridChange: ((Int, Int) -> Void)?
    private var lastGrid = (cols: 0, rows: 0)

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        if let remoteInput { remoteInput(data) } else { super.send(source: source, data: data) }
    }

    override func layout() { super.layout(); checkGrid() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); checkGrid() }
    private func checkGrid() {
        guard onGridChange != nil else { return }
        let c = terminal.cols, r = terminal.rows
        if c != lastGrid.cols || r != lastGrid.rows { lastGrid = (c, r); onGridChange?(c, r) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusObservation = nil
        guard let window else { if hadFocus { hadFocus = false; onFocusChange?(false) }; return }
        // A biblioteca não deixa sobrescrever becomeFirstResponder: acompanhamos o primeiro respondedor da janela.
        focusObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] w, _ in
            guard let self else { return }
            let now = w.firstResponder === self
            if now != self.hadFocus { self.hadFocus = now; self.onFocusChange?(now) }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window else { return }
            w.makeKey()
            w.makeFirstResponder(self)
        }
    }
}

/// O que o resto do app sabe de um terminal: começar, escrever, ler o que está na tela e saber quando terminou.
/// A biblioteca de emulação (SwiftTerm) fica por trás desta porta, para poder trocá-la sem mexer nas telas.
@MainActor
final class TerminalSession: NSObject, LocalProcessTerminalViewDelegate, Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    enum Kind: Equatable { case shell, claude }

    static let scrollbackLines = 10_000
    static let backgroundColor = NSColor(white: 0.04, alpha: 1)
    let kind: Kind
    let startedAt = Date()
    private(set) var appearance = TerminalAppearance()
    let directory: String
    let view: PillTerminalView
    private(set) var exitCode: Int32?
    var onExit: ((Int32?) -> Void)?
    var onTitle: ((String) -> Void)?

    /// Terminal que vive no ptyd: sobrevive a fechar o app. nil = terminal local, como sempre foi.
    private(set) var remote: (stream: PtyStream, client: PtyClient)?
    var isPersistent: Bool { remote != nil }
    /// Ligado em Ajustes (beta, desligado por padrão). Trocável nos testes.
    nonisolated(unsafe) static var persistenceEnabled: () -> Bool = { MainActor.assumeIsolated { Preferences.shared.settings.persistentTerminals } }
    nonisolated(unsafe) static var ptyClient: () -> PtyClient = { PtyClient() }
    /// Só durante a restauração ao abrir o app: o terminal que nasce adota um órfão do ptyd (mesmo tipo e pasta) em vez de abrir outro.
    /// Terminal aberto por você (botão, atalho, "novo Claude") é sempre novo: sem isso, abrir um Claude na pasta pegaria uma conversa antiga.
    nonisolated(unsafe) static var adoptOrphans = false

    /// Variáveis que vazam de outra sessão (Orca, outro Claude Code) e confundem o Claude que vai rodar aqui.
    nonisolated static func cleanEnvironment(_ base: [String: String]) -> [String: String] {
        base.filter { key, _ in
            !(key.hasPrefix("ORCA_") || key.hasPrefix("CLAUDE_CODE_") || ["CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDECODE"].contains(key))
        }
    }

    /// `command` nil abre o shell de login do usuário; senão roda o comando por esse shell (para achar o PATH dele).
    /// `adopt`: traz para a tela este terminal do ptyd (o "Mostrar" dos terminais em segundo plano). Se não der (ele acabou), não abre nenhum processo local:
    /// o terminal fica como encerrado e quem chamou descarta (`isPersistent` é false).
    init(kind: Kind, directory: String, command: String? = nil, frame: NSRect = NSRect(x: 0, y: 0, width: 640, height: 360),
         environment: [String: String] = ProcessInfo.processInfo.environment, adopt: PtyProtocol.SessionInfo? = nil) {
        self.kind = kind; self.directory = directory
        view = PillTerminalView(frame: frame)
        super.init()
        view.processDelegate = self
        apply(TerminalAppearance(Preferences.shared.settings))
        // A barra de rolagem do emulador (sempre visível com mouse ligado) é feia e ocupa largura; a rolagem continua pelo mouse e pelo trackpad.
        view.subviews.compactMap { $0 as? NSScroller }.forEach { $0.isHidden = true }
        view.terminal.changeScrollback(Self.scrollbackLines)      // servidores de desenvolvimento geram muito log; o padrão da biblioteca (500) perde o começo
        var env = Self.cleanEnvironment(environment)
        env["TERM"] = "xterm-256color"; env["COLORTERM"] = "truecolor"
        let shell = env["SHELL"] ?? "/bin/zsh"
        let args = command.map { ["-l", "-i", "-c", $0] } ?? ["-l"]
        let envList = env.map { "\($0.key)=\($0.value)" }
        if let adopt {
            if !attachPersistent(shell: shell, args: args, env: envList, adopting: adopt) { exitCode = -1 }
            return
        }
        if Self.persistenceEnabled(), attachPersistent(shell: shell, args: args, env: envList) { return }
        view.startProcess(executable: shell, args: args, environment: envList, currentDirectory: directory)
    }

    /// Abre (ou, ao restaurar, adota um terminal órfão da mesma pasta, deixado por uma execução anterior) no ptyd e liga a tela a ele.
    /// false: o ptyd não respondeu; o chamador cai para o terminal local.
    private func attachPersistent(shell: String, args: [String], env: [String], adopting chosen: PtyProtocol.SessionInfo? = nil) -> Bool {
        let client = Self.ptyClient()
        guard client.ensureRunning() else { return false }
        let cols = view.terminal.cols, rows = view.terminal.rows
        let kindName = kind == .claude ? "claude" : "shell"
        // Vários Claude na mesma pasta: tanto faz qual órfão cada um adota (o nome de cada conversa vem do processo, pelos hooks, e não da ordem).
        let orphan = chosen ?? (Self.adoptOrphans ? client.list()?.first { $0.kind == kindName && $0.cwd == directory && $0.attached == 0 && $0.exitCode == nil } : nil)
        let id: String, replay: Bool
        if let orphan { id = orphan.id; replay = true }
        else {
            guard let spawned = client.spawn(.init(kind: kindName, cwd: directory, exe: shell, args: [shell] + args, env: env, cols: cols, rows: rows)) else { return false }
            id = spawned.id; replay = false
        }
        // Ao adotar, o terminal NÃO é redimensionado ao tamanho que a view tem agora (ainda o padrão, antes de a janela existir): o replay foi escrito na largura
        // que o terminal tinha, e despejado numa largura menor ele quebra linhas (o "%" que o zsh imprime ao iniciar sobrava no topo). A view assume o tamanho do
        // terminal antes de receber o replay; o layout real, depois, redimensiona de verdade e o conteúdo se ajusta como num redimensionamento normal.
        guard let (stream, info) = client.attach(id: id, replay: replay, cols: replay ? 0 : cols, rows: replay ? 0 : rows) else { return false }
        if replay, info.cols > 1, info.rows > 1 { view.terminal.resize(cols: info.cols, rows: info.rows) }
        remote = (stream, client)
        view.remoteInput = { [weak stream] in stream?.input($0) }
        view.onGridChange = { [weak stream] c, r in stream?.resize(cols: c, rows: r) }
        stream.onData = { [weak self] d in self?.view.feed(byteArray: ArraySlice([UInt8](d))) }
        stream.onExit = { [weak self] code in guard let self else { return }; self.processTerminated(source: self.view, exitCode: code) }
        stream.onClose = { [weak self] in guard let self, self.exitCode == nil else { return }; self.processTerminated(source: self.view, exitCode: -1) }          // o ptyd caiu ou outro app assumiu
        stream.start()
        if let code = info.exitCode { exitCode = code; processTerminated(source: view, exitCode: code) }          // já tinha acabado: o estado vale na hora, os avisos chegam depois
        return true
    }

    /// Tema e opacidade. O fundo padrão do emulador fica totalmente transparente: quem desenha o fundo (com a opacidade e o desfoque)
    /// é a superfície em volta, para a margem e o terminal terem a mesma cor e a opacidade não somar duas vezes.
    func apply(_ a: TerminalAppearance) {
        appearance = a
        view.nativeBackgroundColor = TerminalTheme.color(a.theme.background)
        view.nativeForegroundColor = TerminalTheme.color(a.theme.foreground)
        view.installColors((a.theme.ansi?.map(TerminalTheme.termColor)) ?? SwiftTerm.Color.defaultInstalledColors)
        view.backgroundOpacity = 0
        if view.font.pointSize != a.fontSize { view.font = NSFont.monospacedSystemFont(ofSize: a.fontSize, weight: .regular) }
    }

    /// Busca na tela e no histórico (10.000 linhas), sem diferenciar maiúsculas. Seleciona e rola até o achado.
    /// `restart` recomeça do topo (texto novo); sem ele, vai ao próximo/anterior. Devolve "posição, total" para o contador.
    @discardableResult
    func find(_ term: String, forward: Bool = true, restart: Bool = false) -> (index: Int, total: Int) {
        guard !term.isEmpty else { clearFind(); return (0, 0) }
        if restart { view.clearSearch() }
        _ = forward ? view.findNext(term) : view.findPrevious(term)
        return view.searchMatchSummary(term)
    }
    func clearFind() { view.clearSearch() }

    /// O texto que está na tela agora (para testes e para o futuro "o que mudou").
    /// Células vazias vêm como caractere nulo; viram espaço para o texto poder ser lido e comparado.
    var screenText: String { (String(data: view.terminal.getBufferAsData(), encoding: .utf8) ?? "").replacingOccurrences(of: "\0", with: " ") }

    /// A última linha com texto na tela (por exemplo "ready in 412 ms"). Lê só as linhas visíveis, de baixo para cima.
    var lastLine: String {
        let t: Terminal = view.terminal
        for r in stride(from: t.rows - 1, through: 0, by: -1) {
            let text = (t.getLine(row: r)?.translateToString(trimRight: true) ?? "").replacingOccurrences(of: "\0", with: " ").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { return text }
        }
        return ""
    }

    /// Há um comando rodando em primeiro plano (servidor, build…) ou só o prompt esperando? Só vale para o terminal comum:
    /// no Claude o programa É o terminal, e ele esperando sua mensagem continua "aberto".
    var isBusy: Bool {
        if let r = remote { return kind == .shell && exitCode == nil && (r.client.status(id: r.stream.id)?.busy ?? false) }
        guard kind == .shell, exitCode == nil, view.process.childfd >= 0, shellPid > 0 else { return false }
        let foreground = tcgetpgrp(view.process.childfd)
        return foreground > 0 && foreground != shellPid
    }

    /// O processo do shell (pai de tudo o que roda neste terminal).
    var shellPid: Int32 { remote?.stream.pid ?? view.process.shellPid }

    func send(_ text: String) { view.send(txt: text) }
    /// Solta a conexão com o ptyd sem encerrar nada (é o que acontece ao fechar o app): o terminal segue vivo lá e pode ser adotado depois.
    func detachPersistent() { remote?.stream.close() }

    /// Encerra de vez. No terminal persistente isso manda o ptyd matar o processo e esquecer a sessão (fechar o app não passa por aqui).
    func terminate() {
        if let r = remote { r.client.kill(id: r.stream.id, forget: true); r.stream.close(); return }
        view.process.terminate()
    }

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onTitle?(title) } }
    }
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        // A biblioteca entrega o status bruto do wait(): o código de saída fica no segundo byte (3 chega como 768).
        let code = exitCode.map { $0 > 255 ? ($0 >> 8) & 0xFF : $0 }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.exitCode = code; self.onExit?(code) } }
    }
}

/// Aviso ao sair do Filchr: os terminais vivem dentro do app, então fechá-lo encerra tudo o que estiver rodando neles.
enum QuitGuard {
    /// O aviso de três botões: persistentes com trabalho em andamento.
    static func choiceMessage(busy: Int) -> (title: String, detail: String) {
        ("Sair do Filchr?", "Há \(busy) \(busy == 1 ? "terminal com trabalho em andamento" : "terminais com trabalho em andamento") (comando rodando ou Claude trabalhando). Se você sair e manter, \(busy == 1 ? "ele continua" : "eles continuam") em segundo plano e \(busy == 1 ? "volta" : "voltam") quando você abrir o Filchr.")
    }

    /// `liveTerminals` são os que morrem ao sair; `persistent` são os que continuam no ptyd (só entram na explicação).
    static func message(liveTerminals n: Int, persistent p: Int = 0) -> (title: String, detail: String)? {
        guard n > 0 else { return nil }
        let title = n == 1 ? "Há 1 terminal aberto" : "Há \(n) terminais abertos"
        var detail = "Sair do Filchr encerra \(n == 1 ? "o terminal" : "os terminais") e o que estiver rodando \(n == 1 ? "nele" : "neles"), como servidores de desenvolvimento."
        if p > 0 { detail += " \(p == 1 ? "O terminal persistente continua" : "Os \(p) terminais persistentes continuam") rodando em segundo plano." }
        return (title, detail)
    }
}

/// Escreve numa sessão do Claude que roda num terminal do Filchr. Sem canal e sem Orca: o app é dono do terminal.
/// O texto vai como colagem delimitada (se o programa a pediu) e o Enter vai separado, um instante depois: um "\r" dentro da mesma
/// rajada seria tratado como parte da colagem, e o Claude pularia a linha em vez de enviar.
enum EmbeddedSender {
    static let enterDelay: Duration = .milliseconds(90)

    @MainActor static func send(_ raw: String, to terminal: TerminalSession) async -> Result<Void, TerminalSender.Failure> {
        guard terminal.exitCode == nil else { return .failure(.rejected) }
        guard let text = TerminalSender.sanitize(raw) else { return .failure(.empty) }
        terminal.send(paste(text, bracketed: terminal.view.terminal.bracketedPasteMode))
        try? await Task.sleep(for: enterDelay)
        guard terminal.exitCode == nil else { return .failure(.rejected) }
        terminal.send("\r")
        return .success(())
    }

    /// Interromper a resposta em andamento: o Claude Code usa a tecla Esc.
    @MainActor static func interrupt(_ terminal: TerminalSession) -> Result<Void, TerminalSender.Failure> {
        guard terminal.exitCode == nil else { return .failure(.rejected) }
        terminal.send("\u{1B}")
        return .success(())
    }

    static func paste(_ text: String, bracketed: Bool) -> String { bracketed ? "\u{1B}[200~\(text)\u{1B}[201~" : text }
}

extension ShellState {
    /// Terminais vivos que continuam no ptyd quando o app fecha.
    var persistentTerminalCount: Int { terminals.values.filter { $0.exitCode == nil && $0.isPersistent }.count }
}

extension ShellState {
    /// Traz para a tela um terminal que ficou no ptyd sem card ("Mostrar" em Ajustes). false: ele já tinha acabado.
    @discardableResult
    func showBackground(_ info: PtyProtocol.SessionInfo) -> Bool {
        let t = TerminalSession(kind: info.kind == "claude" ? .claude : .shell, directory: info.cwd, command: nil, adopt: info)
        guard t.isPersistent else { return false }
        guard t.exitCode == nil else { t.terminate(); return false }          // acabou entre a lista e o clique: não vira card; o ptyd o esquece
        register(t)
        return true
    }

    /// Quantos terminais persistentes têm trabalho em andamento: comando em primeiro plano ou Claude trabalhando.
    func busyPersistentTerminalCount(sessions: [AgentSession], isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> Int {
        terminals.values.filter { t in
            guard t.isPersistent, t.exitCode == nil else { return false }
            if t.kind == .shell { return t.isBusy }
            return sessions.contains { $0.pid > 1 && isInside($0.pid, t.shellPid) && $0.status == .working }
        }.count
    }
}
