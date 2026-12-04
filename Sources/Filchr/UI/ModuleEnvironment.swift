import SwiftUI

private struct ModulesKey: EnvironmentKey { static let defaultValue: ModuleRegistry? = nil }

extension EnvironmentValues {
    /// O registro de módulos, injetado uma vez na raiz: as telas o consultam daqui, em vez de receber um parâmetro novo por módulo.
    var modules: ModuleRegistry? {
        get { self[ModulesKey.self] }
        set { self[ModulesKey.self] = newValue }
    }
}

extension ViewMode {
    /// Ordem e nomes de antes de existir o registro (previews e testes de captura, que não o injetam).
    static let defaultTabs: [(mode: ViewMode, title: String)] = [(.claude, "Agentes"), (.spotify, "Música")]
}
