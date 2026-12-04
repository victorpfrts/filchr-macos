import AppKit
import Foundation

/// Estados que a janela de ajustes pode mostrar na pílula de verdade, com dados de exemplo.
enum PreviewTarget: String, CaseIterable, Identifiable {
    case extended, mini, list, conversation
    var id: String { rawValue }
    var label: String {
        switch self {
        case .extended: return "Fechada"
        case .mini: return "Pedido"
        case .list: return "Lista"
        case .conversation: return "Conversa"
        }
    }
}

extension PreviewTarget {
    /// Qual estado da pílula cada ajuste afeta (e portanto o que deve abrir enquanto ele é mexido).
    enum Control { case listWidth, listRows, conversationWidth, conversationHeight, wing, closedHeight }
    static func showing(_ c: Control) -> PreviewTarget {
        switch c {
        case .listWidth, .listRows: return .list
        case .conversationWidth, .conversationHeight: return .conversation
        case .wing, .closedHeight: return .extended
        }
    }
}

/// Mostra a pílula no estado certo enquanto um ajuste é mexido e a recolhe pouco depois.
/// Se o usuário fixou uma prévia manual, volta a ela em vez de fechar.
@MainActor
final class PreviewCoordinator: ObservableObject {
    private let store: SessionStore
    private let linger: Double
    private let hoverLinger: Double
    private var hideTask: Task<Void, Never>?
    private(set) var pinned: PreviewTarget?
    private(set) var hovered: PreviewTarget?

    /// `linger`: quanto a prévia fica depois de soltar um slider. `hoverLinger`: depois de o mouse sair do grupo
    /// (curto, mas não zero: ao passar de uma linha para outra do mesmo grupo a pílula não pisca).
    init(store: SessionStore, linger: Double = 2.5, hoverLinger: Double = 0.7) {
        self.store = store; self.linger = linger; self.hoverLinger = hoverLinger
    }

    /// O mouse entrou (ou saiu, com nil) de um grupo de ajustes: mostra o estado daquele grupo.
    func hover(_ target: PreviewTarget?) {
        hovered = target
        hideTask?.cancel()
        if let target { store.startPreview(target); return }
        hideTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(hoverLinger))
            if !Task.isCancelled { settle() }
        }
    }

    /// Chamado quando o usuário começa (ou continua) a mexer num controle.
    func adjusting(_ control: PreviewTarget.Control) {
        hideTask?.cancel()
        store.startPreview(.showing(control))
    }

    /// Chamado quando ele solta o controle: mantém a prévia por `linger` segundos e depois assenta.
    func finishedAdjusting() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(linger))
            if !Task.isCancelled { settle() }
        }
    }

    /// Prévia manual (chave "manter aberta"): nil desliga.
    func pin(_ target: PreviewTarget?) {
        pinned = target
        hideTask?.cancel()
        settle()
    }

    func stop() {
        hideTask?.cancel()
        pinned = nil
        hovered = nil
        store.stopPreview()
    }

    /// Quem manda ao assentar: o grupo sob o mouse, depois a prévia fixada; sem nenhum, fecha.
    private func settle() {
        if let t = hovered ?? pinned { store.startPreview(t) } else { store.stopPreview() }
    }
}

enum DemoData {
    static let prefix = "demo-"

    /// Só para desenvolvimento (FILCHR_DEMO_IMAGES=N): N prints de exemplo já salvos, para ver a fileira de anexos.
    @MainActor static func samplePastedImages(_ count: Int) -> [PastedImage] {
        let colors: [NSColor] = [.systemGreen, .systemOrange, .systemBlue, .systemPurple, .systemPink]
        return (0..<count).compactMap { i in
            let img = NSImage(size: NSSize(width: 320, height: 200))
            img.lockFocus()
            NSColor(white: 0.13, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 320, height: 200).fill()
            NSColor(white: 0.2, alpha: 1).setFill(); NSRect(x: 0, y: 176, width: 320, height: 24).fill()
            colors[i % colors.count].setFill(); NSRect(x: 20, y: 120, width: 190, height: 14).fill()
            NSColor.gray.setFill(); NSRect(x: 20, y: 90, width: 140, height: 12).fill(); NSRect(x: 20, y: 60, width: 220, height: 12).fill()
            img.unlockFocus()
            guard let png = ClipboardImage.pngData(img) else { return nil }
            try? FileManager.default.createDirectory(at: ClipboardImage.folder, withIntermediateDirectories: true)
            let url = ClipboardImage.folder.appendingPathComponent("demo-\(i).png")
            guard (try? png.write(to: url)) != nil else { return nil }
            return PastedImage(path: url.path, thumbnail: ClipboardImage.thumbnail(of: img))
        }
    }

    /// Conversa de exemplo, gravada em ~/.filchr (uma das pastas que o leitor aceita).
    static func transcriptPath() -> String {
        let dir = HookCommand.dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("demo.jsonl")
        func rec(_ o: [String: Any]) -> String { String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data(), as: UTF8.self) }
        func user(_ t: String) -> String { rec(["type": "user", "uuid": UUID().uuidString, "message": ["role": "user", "content": t]]) }
        func assistant(_ blocks: [[String: Any]]) -> String { rec(["type": "assistant", "uuid": UUID().uuidString, "message": ["role": "assistant", "content": blocks]]) }
        func result(_ t: String) -> String { rec(["type": "user", "uuid": UUID().uuidString, "message": ["role": "user", "content": [["type": "tool_result", "content": t]]]]) }
        let lines = [
            user("Refatora o serviço de pedidos para separar a regra de desconto"),
            assistant([["type": "text", "text": "Vou começar pelo **OrderService** e extrair a regra para uma classe própria."]]),
            assistant([["type": "tool_use", "name": "Read", "input": ["file_path": "/Users/voce/app/OrderService.cs"]]]),
            result("412 linhas"),
            assistant([["type": "tool_use", "name": "Edit", "input": ["file_path": "/Users/voce/app/DiscountPolicy.cs"]]]),
            result("Arquivo criado"),
            assistant([["type": "tool_use", "name": "Bash", "input": ["command": "dotnet test"]]]),
            result("Passed! 38 testes, 0 falhas"),
            assistant([["type": "text", "text": "## Pronto\nA regra de desconto agora vive em `DiscountPolicy`, com 38 testes passando."]]),
            user("Ótimo, agora abre o PR"),
            assistant([["type": "text", "text": "Vou preparar o PR com um resumo das mudanças."]]),
        ]
        try? lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    static func sessions(pendingApproval: Bool, transcript: String) -> [AgentSession] {
        func make(_ id: String, _ project: String, _ status: AgentStatus, tool: String = "", cmd: String = "", msg: String = "", age: TimeInterval) -> AgentSession {
            var s = AgentSession(id: prefix + id, project: project, cwd: NSHomeDirectory(), status: status, toolName: tool, command: cmd, message: msg,
                                 startedAt: .now.addingTimeInterval(-age), updatedAt: .now)
            s.transcript = transcript
            return s
        }
        return [
            { var s = make("1", "agent-notch", .working, tool: "Edit", cmd: "OrderService.cs", age: 761); s.phase = .tool; return s }(),
            pendingApproval ? make("2", "acme-app", .waitingApproval, tool: "Bash", cmd: "rm -rf .build && swift build --configuration release", age: 483)
                            : make("2", "acme-app", .working, tool: "Bash", cmd: "swift build", age: 483),
            make("3", "api-gateway", .done, msg: "Concluído: 14 testes passando", age: 1880),
        ]
    }
}
