import SwiftUI

/// Uma linha de projeto: em repouso só o nome (e a branch, se disser algo) e o selo do terminal; os botões aparecem com o mouse em cima
/// ou quando a linha é a escolhida pelo teclado.
struct ProjectLine<Menu: View>: View {
    let project: Project
    let indent: Bool
    let selected: Bool
    let badge: AnyView
    let terminalOpen: Bool
    var git: GitStatus? = nil
    var onGit: () -> Void = {}
    var ci: CIStore? = nil               // para o selo de PR e CI do repositório da pasta
    var onApp: (() -> Void)? = nil       // pílula: abre o projeto no app (arquivos, mudanças, edição)
    var expandable = false                 // tela cheia: a seta que abre Mudanças e Arquivos sob o projeto
    var expanded = false
    var onExpand: () -> Void = {}
    let onShell: () -> Void
    let onClaude: () -> Void
    @ViewBuilder let menu: () -> Menu
    @State private var hovering = false

    var body: some View {
        let active = hovering || selected
        HStack(spacing: 8) {
            if expandable {
                Button(action: onExpand) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(active ? 0.8 : 0.45))
                        .frame(width: 16, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor().accessibilityLabel(expanded ? "Fechar \(project.name)" : "Abrir \(project.name): mudanças e arquivos")
            }
            // Uma linha só (nome à esquerda; branch, ± e PR à direita): o projeto tem a mesma altura dos arquivos que abrem sob ele.
            HStack(spacing: 8) {
                Text(project.name).font(.system(size: Typo.title, weight: expanded ? .semibold : .medium))
                    .foregroundStyle(indent && project.branch == nil ? .white.opacity(Ink.secondary) : .white).lineLimit(1).layoutPriority(1)
                // A branch em cinza ao lado do nome: sempre no projeto aberto (substitui a linha "⎇ master · copiar"); nos outros, só a de trabalho.
                if let b = expanded ? project.branch : ProjectsMetrics.notableBranch(project.branch) {
                    Text(b).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1).truncationMode(.middle).frame(maxWidth: 110, alignment: .leading)          // o nome tem prioridade: a branch é a que encolhe
                        .accessibilityLabel("branch \(b)")
                }
                Spacer(minLength: 4)
                subtitle
            }
            .frame(maxWidth: .infinity, alignment: .leading)          // a máscara vale para a largura da linha (com a do texto, um nome curto era cortado pelo fade)
            .mask(textMask(active: active))
            Spacer(minLength: 6)
            badge
        }
        // Os ícones ficam por cima do fim da linha, só com o mouse (ou o teclado) nela: em repouso o nome usa a largura toda,
        // e com os ícones o fim do texto some num fade em vez de brigar com eles por espaço.
        .overlay(alignment: .trailing) { actions(active: active) }
        .padding(.leading, (indent ? 20 : 10) - (expandable ? 6 : 0)).padding(.trailing, 6).frame(height: ProjectsMetrics.rowHeight - 2)
        .background(active ? Color.white.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: Radius.card))
        .padding(.vertical, 1)
        .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        .onTapGesture { if expandable { onExpand() } }          // tela cheia: clicar na linha abre ou fecha o projeto (os botões da linha têm o clique deles)
        .onHover { hovering = $0 }
        .help(hoverCard)
        .contextMenu { menu() }
        .accessibilityElement(children: .contain)
    }

    private var iconCount: Int { onApp != nil ? 3 : 2 }

    /// Em repouso o texto aparece inteiro; com os ícones, o trecho sob eles esmaece.
    private func textMask(active: Bool) -> some View {
        let iconsWidth = CGFloat(iconCount) * 24
        return HStack(spacing: 0) {
            Rectangle().fill(.black)
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: active ? 24 : 0)
            Color.clear.frame(width: active ? iconsWidth - 24 : 0)
        }
        .animation(.easeOut(duration: 0.14), value: active)
    }

    private func actions(active: Bool) -> some View {
        HStack(spacing: 0) {
            if let onApp {
                HoverIconButton(label: "Abrir \(project.name) no app", tint: .white, rowHovering: active, action: onApp) { _ in
                    Image(systemName: "arrow.up.forward.app").font(.system(size: 10.5))
                }
            }
            HoverIconButton(label: "Abrir um terminal vazio em \(project.name)", tint: terminalOpen ? .ok : .white, rowHovering: active, action: onShell) { _ in
                Image(systemName: "terminal").font(.system(size: 10.5))
            }
            HoverIconButton(label: "Abrir o Claude em \(project.name)", tint: .claude, rowHovering: active, action: onClaude) { hot in
                ClaudeMark(size: 12, color: hot ? .claudeBright : Color.claude.opacity(0.7))
            }
        }
        .padding(.trailing, 6)
        .allowsHitTesting(active)
    }

    /// O que a linha mostra à direita: o selo do git (± N, ↑N) e o de PR e CI. A branch NÃO aparece aqui (ponto azul, hover e projeto aberto), assim todas as linhas têm o mesmo formato.
    /// Numa barra estreita os selos de PR são os primeiros a sair: o que importa (± e ↑) fica, e a linha nunca passa da barra.
    @ViewBuilder private var subtitle: some View {
        if !project.exists {
            Text("pasta não encontrada").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(Color.bad).lineLimit(1)
        } else if project.branch != nil {
            ViewThatFits(in: .horizontal) {
                subtitleLine(ciOn: true)
                subtitleLine(ciOn: false)
            }
        } else if !indent {
            Text(project.shortPath).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1).truncationMode(.head)
        }
    }

    private func subtitleLine(ciOn: Bool) -> some View {
        HStack(spacing: 8) {
            if ciOn, let ci, let repo = project.remoteRepo { ProjectCIBadges(store: ci, repo: repo) }
            if let git, !git.isClean {
                Button(action: onGit) {
                    HStack(spacing: 6) {
                        if git.changed > 0 { Label("\(git.changed)", systemImage: "plusminus").foregroundStyle(Color.warn) }
                        if git.ahead > 0 { Label("\(git.ahead)", systemImage: "arrow.up").foregroundStyle(Color.ink2) }
                    }
                    .labelStyle(CompactLabelStyle())
                    .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().fixedSize()
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor()
                    .help(gitHelp(git)).accessibilityLabel(gitHelp(git))
            }
        }
    }

    /// O cartão do hover (o tooltip do sistema, com o atraso dele): a branch inteira, as mudanças e o caminho.
    private var hoverCard: String {
        var lines = [project.name]
        if let b = project.branch { lines.append("⎇ " + b) }
        if let g = git, !g.isClean {
            var parts: [String] = []
            if g.changed > 0 { parts.append(g.changed == 1 ? "1 mudança" : "\(g.changed) mudanças") }
            if g.ahead > 0 { parts.append("\(g.ahead) à frente do remoto") }
            lines.append(parts.joined(separator: " · "))
        }
        lines.append(project.shortPath)
        return lines.joined(separator: "\n")
    }

    private func gitHelp(_ g: GitStatus) -> String {
        var parts: [String] = []
        if g.changed > 0 { parts.append("\(g.changed) arquivo(s) com mudanças") }
        if g.ahead > 0 { parts.append("\(g.ahead) commit(s) à frente do remoto") }
        return parts.joined(separator: " · ") + ". Clique para ver quais."
    }
}


/// Ícone e número lado a lado, com pouco espaço entre eles (o Label padrão afasta demais).
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon.font(.system(size: 9, weight: .bold)); configuration.title }
    }
}


/// O cabeçalho de um grupo (pasta-mãe). Com o mouse em cima: fundo claro, texto e seta mais fortes, a seta anda um pouco e o cursor vira mão,
/// para ficar claro que a linha inteira é um botão (um clique abre ou fecha).
struct GroupHeader<Menu: View>: View {
    let title: String
    let name: String
    let open: Bool
    let onToggle: () -> Void
    let onShell: () -> Void
    let onClaude: () -> Void
    @ViewBuilder let menu: () -> Menu
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 0.85 : 0.45)).frame(width: 10)
                .offset(x: hovering && !open ? 2 : 0)
            Text(title).font(.system(size: Typo.meta, weight: .medium)).monospacedDigit()          // sem caixa alta: o mesmo tom dos títulos dos painéis
                .foregroundStyle(.white.opacity(hovering ? Ink.primary : Ink.tertiary)).lineLimit(1)
            Spacer(minLength: 6)
            HoverIconButton(label: "Abrir um terminal vazio na pasta-mãe \(name)", tint: .white, rowHovering: hovering, action: onShell) { _ in
                Image(systemName: "terminal").font(.system(size: 10))
            }
            HoverIconButton(label: "Abrir o Claude na pasta-mãe \(name)", tint: .claude, rowHovering: hovering, action: onClaude) { hot in
                ClaudeMark(size: 11, color: hot ? .claudeBright : Color.claude.opacity(0.7))
            }
        }
        .padding(.horizontal, 8).frame(height: ProjectsMetrics.headerHeight)
        .background(Color.white.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: Radius.card))
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onToggle)
        .pointerCursor()
        .contextMenu { menu() }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(name), \(open ? "aberto" : "fechado")")
    }
}


/// Botão de ícone do cabeçalho do grupo: fica escondido e desliza para dentro quando o mouse chega na linha (a lista fica limpa em repouso).
/// Com o mouse no próprio ícone, ele acende por completo. `tint` é a cor do ícone (branco para o terminal, laranja para o Claude).
struct HoverIconButton<Icon: View>: View {
    let label: String
    let tint: Color
    let rowHovering: Bool
    let action: () -> Void
    @ViewBuilder let icon: (Bool) -> Icon         // recebe se o mouse está no ícone: a estrela do Claude tem cor própria e precisa dela para acender
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            icon(hovering).frame(width: 24, height: 24)
                .foregroundStyle(tint.opacity(hovering ? 1 : 0.6))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableIconStyle())
        .opacity(rowHovering ? 1 : 0)
        .offset(x: rowHovering ? 0 : 4)
        .animation(.easeOut(duration: 0.14), value: rowHovering)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .pointerCursor()
        .accessibilityLabel(label)
    }
}


struct PressableIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.92 : 1).animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}


/// Os selos de PR e CI de uma pasta (os meus PRs no repositório dela e os que espero revisar). Clicar abre o mais importante no navegador.
struct ProjectCIBadges: View {
    @ObservedObject var store: CIStore
    let repo: String

    var body: some View {
        if let snap = store.snapshot {
            ForEach(Array(CIPresentation.projectBadges(repo: repo, snap: snap).enumerated()), id: \.offset) { _, item in
                Button { if let url = item.url { NSWorkspace.shared.open(url) } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.pull").font(.system(size: 8.5, weight: .bold))
                        Text(item.badge.text)
                    }
                    .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit().foregroundStyle(item.badge.tone.color).fixedSize().contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor().help("Abrir no Azure DevOps").accessibilityLabel("\(item.badge.text) em \(repo)")
            }
        }
    }
}
