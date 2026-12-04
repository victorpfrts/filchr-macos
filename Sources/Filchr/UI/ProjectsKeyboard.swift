import Foundation

/// As teclas da lista de projetos na tela cheia.
enum ProjectsListKey: Equatable { case up, down, left, right, enter, escape }

/// O que cada tecla faz na lista (projetos, seções, mudanças e arquivos). Pura: decide e devolve um comando; quem executa é o painel.
/// Serve às duas portas de entrada: o campo de busca com foco e a lista com foco (setas sem precisar clicar na busca).
enum ProjectsKeyboard {
    enum Command: Equatable {
        case none
        case move(to: String)                                              // id do item que passa a ter o cursor
        case toggleProject(path: String)
        case toggleSection(project: String, kind: ProjectsMetrics.ProjectSection)
        case toggleFolder(project: String, path: String)
        case openFile(project: String, path: String)
        case openChange(project: String, row: DiffPresentation.Row)
        case openSessionChange(project: String, row: DiffPresentation.Row)
        case launchClaude
        case blurList                                                      // Esc: o foco volta ao terminal
    }

    /// - cursor: o id do item sob o teclado (o cursor ou o projeto escolhido).
    /// - expandable: só a tela cheia abre projetos (a pílula tem outra tela para isso).
    static func command(_ key: ProjectsListKey, items: [ProjectsMetrics.Item], cursor: String?, expandedProject: String?, expandable: Bool) -> Command {
        let item = cursor.flatMap { id in items.first { $0.id == id } }
        switch key {
        case .up, .down:
            guard let id = ProjectsMetrics.moveCursor(current: cursor, ids: ProjectsMetrics.navigableIDs(items), by: key == .down ? 1 : -1) else { return .none }
            return .move(to: id)
        case .escape:
            return .blurList
        case .enter:
            switch item {
            case .sub(.section(let project, let kind, _, _))?: return .toggleSection(project: project, kind: kind)
            case .sub(.change(let project, let row))?: return .openChange(project: project, row: row)
            case .sub(.sessionChange(let project, let row))?: return .openSessionChange(project: project, row: row)
            case .sub(.file(let project, let row))?: return row.isFolder ? .toggleFolder(project: project, path: row.path) : .openFile(project: project, path: row.path)
            default: return .launchClaude          // sobre um projeto, o de sempre: ⏎ abre o Claude
            }
        case .left, .right:
            let open = key == .right
            guard expandable, let item else { return .none }
            switch item {
            case .single(let p), .kid(let p):
                guard p.exists else { return .none }
                return open != (expandedProject == p.path) ? .toggleProject(path: p.path) : .none          // → abre o fechado, ← fecha o aberto
            case .sub(.section(let project, let kind, _, let isOpen)):
                return isOpen != open ? .toggleSection(project: project, kind: kind) : .none
            case .sub(.file(let project, let row)):
                if row.isFolder { return row.isOpen != open ? .toggleFolder(project: project, path: row.path) : .none }
                return open ? .openFile(project: project, path: row.path) : .none
            case .sub(.change(let project, let row)):
                return open ? .openChange(project: project, row: row) : .none
            case .sub(.sessionChange(let project, let row)):
                return open ? .openSessionChange(project: project, row: row) : .none
            default: return .none
            }
        }
    }
}
