import AppKit

/// Seletor de pastas que funciona a partir da pílula (uma janela que não ativa o app e fica acima de tudo).
/// Dois cuidados: o diálogo sobe um nível acima da pílula (senão abre escondido atrás dela) e abre sem bloquear (`begin`, não
/// `runModal`), para o resto do app (música, avisos, a própria pílula) continuar vivo enquanto ele está na tela.
@MainActor
enum FolderPicker {
    static let level = NSWindow.Level(rawValue: NotchPanelController.pillLevel.rawValue + 1)

    static func choose(prompt: String, message: String, multiple: Bool = true, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = multiple
        panel.prompt = prompt
        panel.message = message
        panel.level = level
        NSApp.activate(ignoringOtherApps: true)        // app sem Dock: sem isto o diálogo não vem para a frente
        panel.begin { response in
            if response == .OK { completion(panel.urls) }
        }
    }
}
