import Foundation

/// Os atalhos do Filchr, num só lugar: a página Atalhos dos Ajustes lê daqui (a barra de baixo da janela não os lista mais, para ficar limpa).
/// É dado puro, para testar que nenhum atalho some ou se repete por engano.
enum ShortcutCatalog {
    struct Item: Equatable { let keys: String; let what: String }
    struct Group: Equatable { let title: String; let items: [Item] }

    static let groups: [Group] = [
        Group(title: "Terminais e sessões", items: [
            Item(keys: "⌘1 – ⌘9", what: "Ir para o terminal de número 1 a 9"),
            Item(keys: "⌃Tab · ⌃⇧Tab", what: "Alternar entre os terminais"),
            Item(keys: "⌘T", what: "Novo terminal na pasta do atual"),
            Item(keys: "⌘W", what: "Fechar o terminal à vista"),
            Item(keys: "⌘J", what: "Ir para a próxima sessão que espera você"),
            Item(keys: "⌘K", what: "Trocar de sessão ou abrir uma conversa (busca)"),
            Item(keys: "⌘H", what: "Histórico de conversas"),
        ]),
        Group(title: "Projetos e arquivos", items: [
            Item(keys: "⌘B", what: "Mostrar ou esconder a barra lateral de projetos"),
            Item(keys: "⌘P", what: "Abrir arquivo por nome, no projeto em uso"),
            Item(keys: "⌘⇧D", what: "Ver as mudanças do projeto em uso"),
            Item(keys: "⌘S", what: "Salvar o arquivo aberto (nunca é automático)"),
            Item(keys: "⌘\\", what: "Mostrar ou esconder o painel de arquivo ao lado do terminal"),
            Item(keys: "⌘F", what: "Buscar no terminal ou no arquivo"),
            Item(keys: "Esc", what: "Voltar do diff ou do arquivo para o terminal"),
        ]),
        Group(title: "Lista de projetos (com o foco nela)", items: [
            Item(keys: "↑ ↓", what: "Mover entre projetos, mudanças e arquivos"),
            Item(keys: "→ ←", what: "Abrir ou fechar o item"),
            Item(keys: "⏎", what: "Abrir o item (no projeto: o Claude)"),
            Item(keys: "⌘⏎", what: "Abrir um terminal no projeto"),
            Item(keys: "⌥⏎", what: "Abrir no Terminal do macOS"),
        ]),
        Group(title: "Texto e janela", items: [
            Item(keys: "⌘+ · ⌘− · ⌘0", what: "Aumentar, diminuir e restaurar a fonte do terminal"),
            Item(keys: "⇧⌘W", what: "Fechar a janela do app (os terminais continuam)"),
            Item(keys: "⌘/", what: "Abrir esta lista de atalhos"),
            Item(keys: "⌥Tab · ⌥⇧Tab", what: "Trocar a aba do notch"),
        ]),
    ]
}
