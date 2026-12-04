import SwiftUI

/// Página "Aprovações" dos Ajustes: atalhos globais, regras de "sempre permitir" (revogar) e o registro das últimas decisões.
struct ApprovalsSettingsSections: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var store: SessionStore
    @State private var rulesOn = true
    @State private var audit: [ApprovalAudit.Entry] = []

    var body: some View {
        Group {
            Section {
                Toggle("Atalhos globais para aprovar e negar", isOn: $prefs.settings.approvalHotkeys)
                Text("⌥⌘Y aprova e ⌥⌘N nega o pedido da vez, de qualquer app. Só existem enquanto há um pedido aberto. Comando perigoso e pergunta do Claude não são aprovados por atalho: o ⌥⌘Y abre a lista para você ler.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Atalhos") }

            Section {
                Toggle("Aplicar as regras de \"sempre permitir\"", isOn: Binding(get: { rulesOn }, set: { rulesOn = $0; store.ruleStore?.setEnabled($0); store.bumpRules() }))
                let rules = store.ruleStore?.load().rules ?? []
                if rules.isEmpty {
                    Text("Nenhuma regra. O botão com o selo ✓ no pedido (mini e lista) aprova e cria uma: vale só neste projeto, por 8 h, e só para o mesmo comando (ou para arquivos dentro do projeto).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(rules) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.summary).font(.system(size: Typo.body, design: .monospaced)).lineLimit(1)
                            Text("vence \(r.expiresAt.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Revogar") { store.revokeRule(r.id) }
                    }
                }
                Text("Nunca entram em regra: comandos perigosos, comandos compostos (; && | $( ) redirecionamentos), caminhos sensíveis (.env, .ssh…) e as perguntas e planos do Claude.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Sempre permitir") }

            Section {
                if audit.isEmpty { Text("Sem decisões registradas ainda.").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(audit.enumerated()), id: \.offset) { _, e in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: icon(e)).foregroundStyle(color(e)).frame(width: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(e.project) · \(e.tool)").font(.caption.weight(.semibold))
                            Text(e.detail).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text("\(label(e.via)) · \(e.at.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Últimas decisões") } footer: {
                Text("Fica em ~/.filchr/audit.jsonl, só neste Mac.").font(.caption)
            }
        }
        .onAppear { reload() }
        .onChange(of: store.rulesRevision) { _, _ in reload() }
    }

    private func reload() {
        rulesOn = store.ruleStore?.load().enabled ?? true
        audit = store.audit?.recent(limit: 12) ?? []
    }

    private func icon(_ e: ApprovalAudit.Entry) -> String {
        switch e.decision { case .approved: return "checkmark"; case .denied: return "xmark"; case .auto: return "checkmark.seal"; case .timeout: return "terminal" }
    }
    private func color(_ e: ApprovalAudit.Entry) -> Color {
        switch e.decision { case .approved: return .ok; case .denied: return .bad; case .auto: return .claude; case .timeout: return .secondary }
    }
    private func label(_ v: ApprovalAudit.Via) -> String {
        switch v { case .mini: return "mini"; case .list: return "lista"; case .hotkey: return "atalho"; case .rule: return "regra"; case .terminal: return "terminal" }
    }
}
