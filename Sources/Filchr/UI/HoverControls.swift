import AppKit
import SwiftUI

/// Onde está o mouse, em coordenadas da pílula (origem no canto superior esquerdo). Quem alimenta é o controlador da janela,
/// que já lê a posição do mouse 20 vezes por segundo. É por aqui, e não por eventos do AppKit ou do SwiftUI, que os itens
/// sabem que estão com o mouse em cima: a pílula nunca é o app ativo, e nesse caso o macOS não entrega "mouse entrou".
@MainActor
final class HoverField: ObservableObject {
    static let shared = HoverField()
    static let space = "pill"

    /// nil: o mouse está fora da pílula.
    @Published private(set) var mouse: CGPoint?
    /// De quem é o `mouse`: 0 = a pílula, 1 = a janela de aplicativo. As duas têm coordenadas próprias; as áreas só valem para o hospedeiro do mouse.
    @Published private(set) var mouseHost = 0
    private var pointerFrames: [UUID: (frame: CGRect, kind: PointerKind, host: Int)] = [:]
    /// A janela de aplicativo se liga aqui para refazer as áreas de cursor do sistema quando as áreas clicáveis mudam.
    var onPointerFramesChange: (() -> Void)?
    /// O mesmo para outras janelas (a de Repos, hospedeiro 2): um aviso por hospedeiro, para uma não apagar o da outra.
    var framesObservers: [Int: () -> Void] = [:]
    /// O mesmo para a pílula: com o app ativo (a janela aberta) o sistema passa a mandar no cursor, e a pílula também precisa de áreas de cursor do sistema.
    var onPillFramesChange: (() -> Void)?

    func update(mouse: CGPoint?, host: Int = 0) {
        if mouse != self.mouse || host != mouseHost {
            if host != mouseHost { HoverDebug.log("campo: dono \(mouseHost) → \(host) mouse=\(mouse.map { "\(Int($0.x)),\(Int($0.y))" } ?? "nil")") }
            mouseHost = host; self.mouse = mouse
        }
    }
    func setPointerFrame(_ id: UUID, _ frame: CGRect?, kind: PointerKind = .hand, host: Int = 0) {
        pointerFrames[id] = frame.map { ($0, kind, host) }
        onPointerFramesChange?(); onPillFramesChange?(); for o in framesObservers.values { o() }
    }

    /// As áreas clicáveis de um hospedeiro, para o sistema mostrar o cursor certo sem depender do relógio.
    func pointerRects(host: Int) -> [(frame: CGRect, kind: PointerKind)] {
        pointerFrames.values.filter { $0.host == host }.map { ($0.frame, $0.kind) }
    }

    /// O mouse está sobre algo clicável?
    var overPointer: Bool { pointerKind != nil }

    /// Que cursor vale sob o mouse (a divisória arrastável tem prioridade sobre a mãozinha).
    var pointerKind: PointerKind? {
        guard let m = mouse else { return nil }
        let hits = pointerFrames.values.filter { $0.host == mouseHost && $0.frame.contains(m) }.map(\.kind)
        return hits.contains(.resizeLeftRight) ? .resizeLeftRight : (hits.contains(.resizeUpDown) ? .resizeUpDown : hits.first)
    }

    /// Posição do mouse na tela (origem embaixo à esquerda) para a da pílula (origem em cima à esquerda).
    static func contentPoint(screenMouse m: CGPoint, panelFrame f: CGRect) -> CGPoint {
        CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
    }
}

/// Qual hospedeiro desenha esta view: 0 = a pílula (padrão), 1 = a janela de aplicativo. Cada um tem o seu sistema de coordenadas do mouse.
private struct HoverHostKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    var hoverHost: Int {
        get { self[HoverHostKey.self] }
        set { self[HoverHostKey.self] = newValue }
    }
}

/// Área visível de uma lista com rolagem, em coordenadas da pílula. Itens que rolaram para fora dela não contam como "com o mouse em cima".
private struct HoverClipKey: EnvironmentKey { static let defaultValue: CGRect? = nil }
extension EnvironmentValues {
    var hoverClip: CGRect? {
        get { self[HoverClipKey.self] }
        set { self[HoverClipKey.self] = newValue }
    }
}

/// Avisa quando o mouse entra e sai da área da view e, com `pointer`, marca a área como clicável (mãozinha).
struct HoverArea: ViewModifier {
    var pointer: Bool
    var kind: PointerKind = .hand
    var onChange: (Bool) -> Void
    @ObservedObject private var field = HoverField.shared
    @Environment(\.hoverClip) private var clip
    @Environment(\.hoverHost) private var host
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    @State private var inside = false

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { track(g.frame(in: .named(HoverField.space))) }
                    .onChange(of: g.frame(in: .named(HoverField.space))) { _, f in track(f) }
            })
            .onChange(of: clip) { _, _ in track(frame) }
            .onChange(of: pointer) { _, now in          // a área clicável pode ligar e desligar sem a view sair do lugar
                if now { track(frame) } else { field.setPointerFrame(id, nil) }
            }
            .onChange(of: field.mouse) { _, _ in recompute() }
            .onChange(of: field.mouseHost) { _, _ in recompute() }          // o mouse mudou de dono (pílula ↔ janela) sem mudar de ponto
            .onDisappear {
                field.setPointerFrame(id, nil)
                if inside { inside = false; onChange(false) }
            }
    }

    private func recompute() {
        let now = field.mouseHost == host && (field.mouse.map { frame.contains($0) } ?? false)
        if now != inside { inside = now; onChange(now) }
    }

    private func track(_ full: CGRect) {
        // Numa lista com rolagem, só a parte visível conta (um item rolado para baixo do player não pode "sentir" o mouse).
        let f = clip.map { full.intersection($0) } ?? full
        frame = f
        if pointer { field.setPointerFrame(id, f.isNull ? nil : f, kind: kind, host: host) }
        if f.isNull { if inside { inside = false; onChange(false) }; return }
        // A lista pode abrir com o mouse já em cima: confere na hora, sem esperar o mouse se mexer.
        if let m = field.mouse, field.mouseHost == host, f.contains(m), !inside { inside = true; onChange(true) }
    }
}

extension View {
    /// Chama `onChange` quando o mouse entra ou sai; com `pointer`, a área ganha a mãozinha.
    func hoverTracking(pointer: Bool = false, kind: PointerKind = .hand, _ onChange: @escaping (Bool) -> Void = { _ in }) -> some View {
        modifier(HoverArea(pointer: pointer, kind: kind, onChange: onChange))
    }
    /// Divisória que se arrasta para os lados: cursor de redimensionar.
    func resizeCursor() -> some View { hoverTracking(pointer: true, kind: .resizeLeftRight) }
    func resizeVerticalCursor() -> some View { hoverTracking(pointer: true, kind: .resizeUpDown) }
    /// Mãozinha (cursor de clique) sobre o que se clica.
    func pointerCursor() -> some View { hoverTracking(pointer: true) }
}

/// A pílula não é o app em primeiro plano (o terminal é), e o macOS ignora o cursor de quem está em segundo plano.
/// Esta chamada, usada por vários apps de barra de menus, pede ao sistema que aceite o cursor deste app mesmo assim.
/// Se o símbolo não existir numa versão futura do macOS, nada acontece.
enum BackgroundCursor {
    static func enable() {
        typealias MainConn = @convention(c) () -> UInt32
        typealias SetProp = @convention(c) (UInt32, UInt32, CFString, CFTypeRef) -> Int32
        guard let h = dlopen(nil, RTLD_NOW),
              let a = dlsym(h, "CGSMainConnectionID"), let b = dlsym(h, "CGSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(a, to: MainConn.self)()
        _ = unsafeBitCast(b, to: SetProp.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

/// Feedback do toque: o botão encolhe um pouco enquanto está pressionado.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// Botão de ícone do player: cinza em repouso; ao passar o mouse, o ícone toma a cor de destaque (a do álbum), sem fundo.
/// `dot` (aleatório e repetir): nil = sem ponto; true/false = ponto visível ou não, sinalizando "ligado".
struct GlyphButton: View {
    let symbol: String
    let label: String
    var size = CGSize(width: 28, height: 32)
    var fontSize: CGFloat = 12
    var idle: Color = .white.opacity(0.6)
    var accent: Color = .white
    var dot: Bool? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: fontSize, weight: .bold))
                if let dot { Circle().frame(width: 3.5, height: 3.5).opacity(dot ? 1 : 0) }
            }
            .foregroundStyle(hovering ? accent : idle)
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .hoverTracking(pointer: true) { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(label)
    }
}

/// Play/pause: círculo branco. Ao passar o mouse, com a cor do álbum ligada, o círculo toma essa cor (sem crescer).
struct PlayButton: View {
    let isPlaying: Bool
    var size: CGFloat = 32
    var fontSize: CGFloat = 13
    var accent: Color?            // nil: continua branco
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: fontSize, weight: .bold)).foregroundStyle(.black)
                .frame(width: size, height: size)
                .background(hovering ? (accent ?? .white) : .white, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .hoverTracking(pointer: true) { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(isPlaying ? "Pausar" : "Tocar")
    }
}

/// A view que hospeda a pílula. Ela escolhe o cursor no MESMO evento de movimento do mouse em que o sistema voltaria para a seta.
/// Antes o app reafirmava a mãozinha a cada 50 ms, e o sistema voltava para a seta a cada movimento: os dois se alternavam
/// e o cursor piscava sobre qualquer coisa clicável.
final class PillHostingView<Root: View>: NSHostingView<Root> {
    var onPointerMove: (() -> Void)?

    /// A pílula é um painel que não ativa o app: sem isto, o primeiro clique só "acordava" a janela e o botão só respondia ao segundo.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Com o app ativo (a janela de aplicativo aberta) o sistema desfaz o cursor a cada movimento, e escolher o cursor "no mesmo evento" passa a brigar com ele
    /// (o cursor piscava entre a mão e a seta). Nesse caso a pílula usa áreas de cursor do sistema, como a janela. Em segundo plano, continua escolhendo ela.
    override func resetCursorRects() {
        super.resetCursorRects()
        for (frame, kind) in HoverField.shared.pointerRects(host: 0) {
            guard let r = HoverHostingView<EmptyView>.cursorRect(for: frame, in: bounds, flipped: isFlipped) else { continue }
            addCursorRect(r, cursor: kind.cursor)
        }
    }

    static var appIsActive: Bool { MainActor.assumeIsolated { NSApp?.isActive ?? false } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); probe("mouseMoved"); onPointerMove?() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); probe("mouseEntered"); onPointerMove?() }
    override func cursorUpdate(with event: NSEvent) {
        probe("cursorUpdate"); onPointerMove?()
        if Self.appIsActive { super.cursorUpdate(with: event) }          // app ativo: valem as áreas de cursor do sistema. Em segundo plano o super escolheria a seta, então não é chamado
    }
    private func probe(_ what: String) { MainActor.assumeIsolated { CursorProbe.shared?.log("  evento \(what)") } }
}

/// Decide o cursor a partir do estado. Separado para testar: só "mexe" no cursor quando ele precisa mudar.
enum PointerKind: Equatable {
    case hand, resizeLeftRight, resizeUpDown
    var cursor: NSCursor { switch self { case .hand: return .pointingHand; case .resizeLeftRight: return .resizeLeftRight; case .resizeUpDown: return .resizeUpDown } }
}

enum PillCursor {
    /// `want`: o cursor que o que está sob o mouse pede (nil = nada especial). `owned`: o que o app definiu por último. `shown`: o cursor que o
    /// SISTEMA está mostrando agora (não o que o app pediu: o sistema pode ter voltado à seta por conta própria).
    /// Devolve o que definir, ou nil se já está certo.
    static func next(want: PointerKind?, owned: PointerKind?, shown: NSCursor) -> NSCursor? {
        if let want { return matches(shown, want) ? nil : want.cursor }
        if let owned, matches(shown, owned) { return NSCursor.arrow }
        return nil
    }

    static func matches(_ c: NSCursor, _ kind: PointerKind) -> Bool { signature(c) == signature(kind.cursor) }

    /// Compatível com o uso só da mãozinha.
    static func next(wantsHand: Bool, handIsSet: Bool, shown: NSCursor) -> NSCursor? {
        next(want: wantsHand ? .hand : nil, owned: handIsSet ? .hand : nil, shown: shown)
    }

    /// Assinatura de um cursor (tamanho da imagem e ponto ativo): `NSCursor` não é comparável por identidade quando vem do sistema.
    static func signature(_ c: NSCursor) -> String { "\(Int(c.image.size.width))x\(Int(c.image.size.height))@\(Int(c.hotSpot.x)),\(Int(c.hotSpot.y))" }
    static func isHand(_ c: NSCursor) -> Bool { signature(c) == signature(.pointingHand) }
    static func name(_ c: NSCursor) -> String {
        if isHand(c) { return "mão" }
        if signature(c) == signature(.arrow) { return "seta" }
        if signature(c) == signature(.iBeam) { return "texto" }
        if signature(c) == signature(.resizeLeftRight) || signature(c) == signature(.resizeUpDown) { return "redimensionar" }
        return "outro(\(signature(c)))"
    }
}

/// Diagnóstico do cursor, ligado por `FILCHR_CURSOR_PROBE=<arquivo>`: registra cada troca do cursor que o sistema mostra, com a
/// hora em milissegundos, e cada vez que o app define o cursor e por qual caminho (movimento, cursorUpdate ou relógio).
/// Serve para ver, no mesmo arquivo, quem troca para a seta e quando.
@MainActor
final class CursorProbe {
    static let shared: CursorProbe? = ProcessInfo.processInfo.environment["FILCHR_CURSOR_PROBE"].map { CursorProbe(path: $0) }
    private let handle: FileHandle?
    private let start = Date()
    private var last = ""
    private var timer: Timer?

    private init(path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        handle = FileHandle(forWritingAtPath: path)
        log("início")
        timer = Timer.scheduledTimer(withTimeInterval: 0.002, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
    }

    func log(_ text: String) {
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        handle?.write(Data("\(ms) \(text)\n".utf8))
    }
    func set(_ source: String, _ cursor: NSCursor) { log("  app define \(PillCursor.name(cursor)) via \(source)") }

    private func sample() {
        guard let c = NSCursor.currentSystem else { return }
        let name = PillCursor.name(c)
        if name != last { log("SISTEMA mostra \(name)"); last = name }
    }
}


/// O que um atalho faz na tela cheia. Só com ⌘, mais ⌃Tab (os programas do terminal usam Ctrl e Esc), e o Esc só sai quando o foco NÃO está no terminal.
enum FullscreenAction: Equatable { case none, goTo(Int), closeCurrent, cycle(Int), newTerminal, nextNeedingYou, openSwitcher, closeSwitcher, fontBigger, fontSmaller, fontReset, openFind, closeFind, blurField, toggleHistory, closeHistory, saveFile, findInFile, closeViewer, showChanges, openQuickOpen, closeQuickOpen, closeWindow, listKey(ProjectsListKey), cycleTab(Int), toggleSidebar, toggleEditor }

enum FullscreenKeys {
    static func action(keyCode: UInt16, mods: NSEvent.ModifierFlags, chars: String?, terminalFocused: Bool, switcherOpen: Bool = false, findOpen: Bool = false, fullscreen: Bool = true, fieldFocused: Bool = false, historyOpen: Bool = false, viewer: ViewerScope = .none, viewerFocused: Bool = false, quickOpenOpen: Bool = false, listFocused: Bool = false) -> FullscreenAction {
        let key = chars?.lowercased()
        if quickOpenOpen {           // abrir arquivo (⌘P) é modal como o trocador: só o Esc e o ⌘P fecham, o resto é do campo
            if keyCode == 53, mods.isEmpty { return .closeQuickOpen }
            return mods == .command && key == "p" ? .closeQuickOpen : .none
        }
        if historyOpen {             // a gaveta do histórico também é modal: o Esc e o ⌘H fecham, o resto é do campo de busca
            if keyCode == 53, mods.isEmpty { return .closeHistory }
            return mods == .command && key == "h" ? .closeHistory : .none
        }
        if switcherOpen {            // o trocador é modal: só o Esc e o ⌘K (fechar) são do app, o resto é do campo de busca
            if keyCode == 53, mods.isEmpty { return .closeSwitcher }
            return mods == .command && key == "k" ? .closeSwitcher : .none
        }
        if findOpen {                // a busca também é modal: só o Esc fecha e o ⌘F volta ao campo; o resto é do campo
            if keyCode == 53, mods.isEmpty { return .closeFind }
            return mods == .command && key == "f" ? .openFind : .none
        }
        if viewer == .file, mods == .command, key == "s" { return .saveFile }          // salvar só com ⌘S, nunca automático
        if viewer == .file, mods == .command, key == "f" { return .findInFile }        // ⌘F busca no que está à direita
        if fullscreen, mods == .command, key == "p" { return .openQuickOpen }
        if fullscreen, mods == .command, key == "b" { return .toggleSidebar }
        if fullscreen, mods == [.command, .shift], key == "d" { return .showChanges }
        // A lista de projetos com o foco (clicar numa linha dá o foco): setas, ⏎ e Esc são dela, a não ser que o teclado esteja no terminal ou num campo.
        if listFocused, fullscreen, !terminalFocused, !fieldFocused, mods.isEmpty {
            switch keyCode {
            case 126: return .listKey(.up)
            case 125: return .listKey(.down)
            case 123: return .listKey(.left)
            case 124: return .listKey(.right)
            case 36, 76: return .listKey(.enter)
            case 53: return .listKey(.escape)
            default: break
            }
        }
        if mods == .command, key == "f" { return .openFind }
        if fullscreen, mods == [.command, .shift], key == "w" { return .closeWindow }          // fechar a janela (o ⌘W continua fechando o terminal)
        if mods == .command, let k = key, k.count == 1, let n = Int(k), (1...9).contains(n) { return .goTo(n - 1) }
        if mods == .command, key == "w" { return .closeCurrent }
        if mods == .command, key == "t" { return .newTerminal }
        if mods == .command, key == "k" { return .openSwitcher }
        if mods == .command, key == "h", fullscreen { return .toggleHistory }
        if mods == .command || mods == [.command, .shift], key == "+" || key == "=" { return .fontBigger }       // ⌘= (sem Shift) também aumenta, como nos navegadores
        if mods == .command, key == "-" { return .fontSmaller }
        if mods == .command, key == "0" { return .fontReset }
        if mods == .command, key == "j" { return .nextNeedingYou }
        if mods == .command, key == "\\" { return .toggleEditor }          // ⌘\: mostra ou esconde o painel de arquivo ao lado do terminal
        if keyCode == 48, mods == .option { return .cycleTab(1) }                      // ⌥Tab / ⌥⇧Tab: a próxima aba do notch (Agentes, Projetos, Repos…)
        if keyCode == 48, mods == [.option, .shift] { return .cycleTab(-1) }
        if keyCode == 48, mods == .control { return .cycle(1) }                      // ⌃Tab / ⌃⇧Tab: nenhum programa de terminal usa
        if keyCode == 48, mods == [.control, .shift] { return .cycle(-1) }
        if viewer != .none, keyCode == 53, mods.isEmpty, !terminalFocused, viewerFocused || !fieldFocused { return .closeViewer }      // Esc no diff ou no arquivo volta ao terminal
        if keyCode == 53, mods.isEmpty, !terminalFocused, fieldFocused { return .blurField }      // digitando (conversa, busca): o Esc só larga o campo
        return .none
    }
}


/// Trocar de aba só de passar o mouse (intenção de hover): a aba só vale depois de o mouse ficar `delay` segundos (hoje 0,1 s) em cima dela, para não trocar
/// ao atravessar a barra. Depois de uma troca automática, a próxima só vale se o mouse se mover de verdade (`minMove` pontos): a aba ativa
/// muda de largura e empurra as outras, e sem isto o mouse parado cairia sobre a vizinha e a barra ficaria trocando sozinha.
@MainActor
enum TabHoverIntent {
    static let delay: TimeInterval = 0.1
    static let minMove: CGFloat = 4
    private static var lastFiredAt: CGPoint?

    static func canFire(now: CGPoint = NSEvent.mouseLocation) -> Bool {
        guard let p = lastFiredAt else { return true }
        return hypot(now.x - p.x, now.y - p.y) > minMove
    }
    static func fired(at: CGPoint = NSEvent.mouseLocation) { lastFiredAt = at }
    static func reset() { lastFiredAt = nil }
}

private struct TabHoverSelect: ViewModifier {
    let isOn: Bool
    let action: () -> Void
    @State private var work: DispatchWorkItem?

    func body(content: Content) -> some View {
        content.onHover { inside in
            work?.cancel(); work = nil
            guard inside, !isOn, Preferences.shared.settings.switchTabsOnHover else { return }
            let item = DispatchWorkItem {
                MainActor.assumeIsolated {
                    guard TabHoverIntent.canFire() else { return }
                    TabHoverIntent.fired()
                    action()
                }
            }
            work = item
            DispatchQueue.main.asyncAfter(deadline: .now() + TabHoverIntent.delay, execute: item)
        }
    }
}

extension View {
    /// Escolhe esta aba quando o mouse fica em cima dela (se a opção dos Ajustes estiver ligada e a aba ainda não for a ativa).
    func selectOnHover(isOn: Bool, _ action: @escaping () -> Void) -> some View { modifier(TabHoverSelect(isOn: isOn, action: action)) }
}


/// ⌥Tab troca de aba no notch (na pílula aberta e nas seções da tela cheia), dando a volta. Pura: só decide o índice.
enum TabCycle {
    /// O índice da próxima aba. `current` nil (nenhuma reconhecida) começa pela primeira (ou pela última, andando para trás). nil se não há para onde ir.
    static func next(count: Int, current: Int?, step: Int) -> Int? {
        guard count >= 2 else { return nil }
        guard let current else { return step >= 0 ? 0 : count - 1 }
        return ((current + step) % count + count) % count
    }
}


/// Diagnóstico do hover: só escreve no registro se o arquivo `~/.filchr/hoverlog` existir (nada acontece para quem não o criou).
enum HoverDebug {
    static func log(_ message: @autoclosure () -> String) {
        guard FileManager.default.fileExists(atPath: HookCommand.dir.appendingPathComponent("hoverlog").path) else { return }
        AppLog.shared.info("[hover] " + message())
    }
}
