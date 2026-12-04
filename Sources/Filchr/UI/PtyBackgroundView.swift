import SwiftUI

/// Ajustes › Avançado › Terminais em segundo plano: o que fazer ao sair, os terminais que ficaram no ptyd sem card e o aviso de processo antigo.
struct TerminalsSettingsSection: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var store: PtyBackgroundStore = .shared
    @State private var confirming: String?
    @State private var restartAsk = false

    var body: some View {
        Section {
            Picker("Ao sair com terminais ocupados", selection: $prefs.settings.quitWithTerminals) {
                ForEach(QuitPreference.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text("\u{201C}Ocupado\u{201D} é um comando rodando ou o Claude trabalhando. Com terminais parados o Filchr sai sem perguntar e eles voltam sozinhos. Terminais sem persistência avisam sempre, porque morrem ao sair.")
                .font(.caption).foregroundStyle(.secondary)

            Toggle("Perguntar antes de continuar no Filchr uma conversa que roda fora", isOn: $prefs.settings.askBeforeHandoff)
            Text("Desligado (padrão), o card só mostra o andamento: o Claude de fora é encerrado e a mesma conversa abre aqui, o que leva cerca de 1 s. Um texto digitado e não enviado lá se perde. Trabalhando, o Filchr espera ou pergunta antes de interromper; pedindo permissão, não continua.").font(.caption).foregroundStyle(.secondary)

            if store.snapshot.running, store.snapshot.stale, store.snapshot.aliveTotal > 0 { staleBanner }

            let bg = store.snapshot.background
            if store.snapshot.running {
                HStack {
                    Text(bg.isEmpty ? "Nenhum terminal em segundo plano." : "Em segundo plano: \(bg.count)").font(.system(size: Typo.body, weight: .semibold))
                    Spacer()
                    if bg.count > 1 { Button("Encerrar todos") { Task { await store.endAllBackground() } } }
                }
                ForEach(bg, id: \.id) { row($0) }
                if !bg.isEmpty {
                    Text("Conversas e terminais que estão fora do app: ficaram rodando sem voltar (a restauração estava desligada ou a lista se perdeu) ou foram abertos por `Filchr claude` em outro terminal. \"Mostrar\" assume a conversa aqui (quem estava nela é desconectado, e pode voltar com `Filchr attach`). Sem ninguém conectado por 24 h o terminal é encerrado.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("O processo dos terminais (ptyd) não está rodando. Ele sobe sozinho quando você abre um terminal com a persistência ligada.").font(.caption).foregroundStyle(.secondary)
            }
        } header: { Text("Terminais em segundo plano") }
        .task { while !Task.isCancelled { await store.refresh(); try? await Task.sleep(for: .seconds(4)) } }
    }

    private var staleBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("O processo dos terminais é mais antigo que o app.").font(.system(size: Typo.body, weight: .semibold))
            Text("Ele se atualiza sozinho quando os \(store.snapshot.aliveTotal) terminais acabarem. Se preferir agora, reiniciar encerra todos eles.").font(.caption).foregroundStyle(.secondary)
            if restartAsk {
                HStack { Button("Reiniciar e encerrar \(store.snapshot.aliveTotal)") { restartAsk = false; Task { await store.restartDaemon() } }; Button("Cancelar") { restartAsk = false } }
            } else { Button("Reiniciar agora…") { restartAsk = true } }
        }
        .padding(8).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func row(_ s: PtyProtocol.SessionInfo) -> some View {
        let busy = store.snapshot.busy.contains(s.id)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(((s.cwd as NSString).lastPathComponent) + " · " + (s.kind == "claude" ? "Claude" : "terminal")).font(.system(size: Typo.title, weight: .semibold))
                Text(Self.age(s.startedAt) + (s.attachedBy == "cli" ? " · aberta em outro terminal" : " · sem card no app") + (busy ? " · comando rodando" : "")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Mostrar") { store.show(s) }
            if confirming == s.id {
                Button("Confirmar") { confirming = nil; Task { await store.end(s) } }
                Button("Cancelar") { confirming = nil }
            } else {
                Button("Encerrar") { if busy { confirming = s.id } else { Task { await store.end(s) } } }
            }
        }
    }

    static func age(_ since: Double, now: Date = .now) -> String {
        let m = Int(max(now.timeIntervalSince1970 - since, 0) / 60)
        if m < 1 { return "agora" }
        if m < 60 { return "há \(m) min" }
        if m < 1440 { return "há \(m / 60) h \(m % 60) min" }
        return "há \(m / 1440) d \((m % 1440) / 60) h"
    }
}
