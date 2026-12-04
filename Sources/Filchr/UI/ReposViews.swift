import SwiftUI

// Repos no notch novo e em janela própria (ADR 2026-11-19): o notch só avisa; o detalhe (Board, PRs e Pipelines) fica na janela de Repos.
// Cada aviso leva ao mesmo lugar por um ponto só: `ShellState.openRepos(alertID:)`.

/// Cor e forma de um aviso: quebra em vermelho, o que pede você em laranja, notícia em branco.
enum ReposAlertStyle {
    static func tint(_ kind: CIAlert.Kind) -> Color {
        switch kind {
        case .buildFailed, .checkFailed: return .bad
        case .changesRequested, .conflict, .approval: return .claude
        default: return .ink1
        }
    }
}

/// A aba Repos do notch novo: os avisos que pedem ação (se houver) e os itens do board no seu nome.
/// Clicar abre o app (no aviso, ou no Board); "Azure ↗" abre o link. Com a aba à vista, o Azure é relido (como no painel antigo).
struct ReposAlertsPanel: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var ci: CIStore
    @ObservedObject var alerts: CIAlertSource
    static let alertsShown = 2
    static let itemsShown = 3

    var body: some View {
        let list = alerts.notchAlerts
        let mine = ci.snapshot?.board?.myItems ?? []
        VStack(spacing: 6) {
            if list.isEmpty && mine.isEmpty {
                VStack(spacing: 4) {
                    Text(ci.snapshot?.board == nil ? "Lendo o board…" : "Nada no seu nome").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1)
                    Text("Build quebrado, item no seu nome e revisão aparecem aqui.").font(.system(size: Typo.meta)).foregroundStyle(Color.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if !list.isEmpty {
                    sectionTitle("Avisos", list.count)
                    ForEach(list.prefix(Self.alertsShown)) { a in ReposAlertRow(alert: a) { shell.openRepos(alertID: a.id) } }
                    more(list.count - Self.alertsShown, "avisos")
                }
                if !list.isEmpty && !mine.isEmpty { Color.clear.frame(height: 4) }
                if !mine.isEmpty {
                    sectionTitle("No seu nome", mine.count)
                    ForEach(mine.prefix(Self.itemsShown)) { item in ReposItemRow(item: item) { shell.openRepos(area: .board) } }
                    more(mine.count - Self.itemsShown, "no seu nome")
                }
                Spacer(minLength: 0)
            }
            Button { shell.openRepos() } label: {
                Text("Board, PRs e Pipelines ↗").font(.system(size: Typo.meta)).foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, alignment: .trailing).frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
        }
        .onAppear { ci.setTabVisible(true) }
        .onDisappear { ci.setTabVisible(false) }
    }

    private func sectionTitle(_ title: String, _ n: Int) -> some View {
        Text("\(title) · \(n)").font(.system(size: Typo.caption, weight: .semibold)).textCase(.uppercase).tracking(0.8).foregroundStyle(Color.ink3)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).frame(height: 14)
    }

    @ViewBuilder private func more(_ hidden: Int, _ what: String) -> some View {
        if hidden > 0 {
            Button { shell.openRepos(area: .board) } label: {
                Text("+ \(hidden) \(what) no Repos").font(.system(size: Typo.meta)).foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).frame(height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
        }
    }
}

/// Um item do board no seu nome: número e título; a etapa e há quanto tempo está nela; o selo de parado ou crítico. O corpo abre o Board na janela de Repos.
struct ReposItemRow: View {
    let item: WorkItemSummary
    let openInApp: () -> Void
    @State private var hovering = false

    var body: some View {
        let now = Date()
        let badge = CIPresentation.itemBadge(item, now: now, settings: BoardSettings(Preferences.shared.settings))
        HStack(spacing: 10) {
            Button(action: openInApp) {
                HStack(spacing: 10) {
                    Circle().fill(badge?.tone.color ?? Color.ink3).frame(width: 7, height: 7).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: "#\(item.number) \(item.title)")          // verbatim: sem o separador de milhar ("#7.889").font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1).lineLimit(1)
                        Text("\(item.state) · \(CIPresentation.age(item.stateChangedAt, now: now)) nesta etapa" + (item.linkedPRCount > 0 ? " · \(item.linkedPRCount) PR" + (item.linkedPRCount > 1 ? "s" : "") : ""))
                            .font(.system(size: Typo.meta)).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if let badge { Text(badge.text).font(.system(size: Typo.caption, weight: .semibold)).foregroundStyle(badge.tone.color).lineLimit(1).fixedSize() }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor().help("Ver no Repos")
            if let url = item.url {
                Button { NSWorkspace.shared.open(url) } label: {
                    Text("Azure ↗").font(.system(size: Typo.caption, weight: .medium)).foregroundStyle(Color.ink2)
                        .padding(.horizontal, 6).frame(height: 20).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor().accessibilityLabel("Abrir o item no Azure DevOps")
            }
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 44)
        .background(Color.white.opacity(hovering ? 0.1 : 0.07), in: RoundedRectangle(cornerRadius: Radius.card))
        .hoverTracking { hovering = $0 }
    }
}

/// Uma linha de aviso: ícone do tipo, título e detalhe; à direita, "Azure ↗". O corpo da linha abre o app.
struct ReposAlertRow: View {
    let alert: CIAlert
    let openInApp: () -> Void
    @State private var hovering = false

    var body: some View {
        let tint = ReposAlertStyle.tint(alert.kind)
        HStack(spacing: 10) {
            Button(action: openInApp) {
                HStack(spacing: 10) {
                    Image(systemName: alert.kind.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(alert.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1).lineLimit(1)
                        Text(alert.detail).font(.system(size: Typo.meta)).foregroundStyle(Color.ink2).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
            .help("Ver no Repos")
            if let url = alert.url {
                Button { NSWorkspace.shared.open(url) } label: {
                    Text("Azure ↗").font(.system(size: Typo.caption, weight: .medium)).foregroundStyle(Color.ink2)
                        .padding(.horizontal, 6).frame(height: 20).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor().accessibilityLabel("Abrir no Azure DevOps")
            }
        }
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 44)
        .background(alert.kind == .buildFailed || alert.kind == .checkFailed ? Color.bad.opacity(hovering ? 0.2 : 0.12) : Color.white.opacity(hovering ? 0.1 : 0.07),
                    in: RoundedRectangle(cornerRadius: Radius.card))
        .hoverTracking { hovering = $0 }
    }
}

/// O conteúdo da janela de Repos: o aviso que trouxe você até aqui (se veio de um) e, embaixo, Board, PRs e Pipelines.
struct ReposAppView: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var ci: CIStore
    @ObservedObject var alerts: CIAlertSource

    var body: some View {
        VStack(spacing: 10) {
            if let id = shell.reposFocus, let a = alerts.visibleAlerts.first(where: { $0.id == id }) { focus(a) }
            ReposScreen(store: ci, alerts: alerts)
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    /// O aviso em destaque, com as mesmas saídas do notch: abrir no Azure, dispensar, ou só tirar o destaque.
    private func focus(_ a: CIAlert) -> some View {
        HStack(spacing: 10) {
            Image(systemName: a.kind.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(ReposAlertStyle.tint(a.kind)).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(Color.ink1).lineLimit(1)
                Text(a.detail).font(.system(size: Typo.meta)).foregroundStyle(Color.ink2).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let url = a.url { StartButton(title: "Abrir no Azure ↗", keys: "", primary: true) { NSWorkspace.shared.open(url) } }
            StartButton(title: "Dispensar", keys: "", primary: false) { alerts.dismiss(a.id); shell.reposFocus = nil }
            IconButton(symbol: "xmark", tint: .white.opacity(0.7), label: "Tirar o destaque") { shell.reposFocus = nil }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(a.kind == .buildFailed || a.kind == .checkFailed ? Color.bad.opacity(0.12) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.card))
    }
}
