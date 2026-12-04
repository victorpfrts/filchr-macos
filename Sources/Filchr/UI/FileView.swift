import SwiftUI

/// O arquivo aberto na direita da tela cheia: cabeçalho (voltar, caminho, ● de alterações, Salvar), avisos e o texto editável.
struct FileView: View {
    @ObservedObject var viewer: FileViewerStore
    @ObservedObject private var prefs = Preferences.shared
    let onClose: () -> Void
    var onFocusChange: ((Bool) -> Void)? = nil
    var themeOverride: SyntaxTheme? = nil          // só os testes de captura: não mexem nos Ajustes de verdade
    /// Sem cabeçalho quando quem mostra o arquivo já tem a barra de abas com o nome (o Salvar vai para ela: `FileSaveButton`).
    var showsHeader = true

    var body: some View {
        VStack(spacing: 8) {
            if showsHeader { header }
            if let banner = viewer.banner { bannerView(banner) }
            content
        }
        .task(id: viewer.banner) { if viewer.banner == .saved { try? await Task.sleep(for: .seconds(2)); viewer.clearSavedBanner() } }
        .task(id: viewer.target) {          // olha o disco de tempos em tempos: o Claude pode editar o mesmo arquivo
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(3)); await viewer.checkExternal() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await viewer.checkExternal() } }
    }

    /// O tema escolhido nos Ajustes, com as cores que o usuário trocou por cima.
    private var theme: SyntaxTheme { themeOverride ?? SyntaxThemes.resolved(id: prefs.settings.editorTheme, overrides: prefs.settings.editorColorOverrides) }

    // MARK: cabeçalho

    private var header: some View {
        HStack(spacing: 8) {
            IconButton(symbol: "xmark", tint: .white.opacity(0.75), label: "Fechar o arquivo (Esc)", action: onClose)
            (Text(viewer.target?.relative ?? "").foregroundStyle(.white)
             + Text(viewer.isDirty ? "  ●" : "").foregroundStyle(Color.warn))
                .font(.system(size: Typo.body, weight: .semibold, design: .monospaced)).lineLimit(1).truncationMode(.head)
                .accessibilityLabel((viewer.target?.relative ?? "") + (viewer.isDirty ? ", com alterações não salvas" : ""))
            Spacer(minLength: 6)
            FileSaveButton(viewer: viewer)
        }
    }

    // MARK: avisos

    @ViewBuilder private func bannerView(_ b: FileViewerStore.Banner) -> some View {
        switch b {
        case .saved:
            note("Salvo.", tint: .ok)
        case .reloaded:
            note("O arquivo mudou no disco e foi recarregado.", tint: .ink2)
        case .conflict(let missing):
            card(missing ? "O arquivo foi removido do disco depois que você abriu. Seu texto continua aqui."
                         : "O arquivo mudou no disco depois que você abriu (por outro programa). Salvar agora apagaria essa mudança.", tint: .warn) {
                TextActionButton(title: "Recarregar", prominent: true) { viewer.reloadFromDisk() }
                if !missing { TextActionButton(title: "Ver diferenças", prominent: false) { viewer.showComparison() } }
                TextActionButton(title: missing ? "Recriar o arquivo…" : "Salvar por cima…", prominent: false) { viewer.askOverwrite() }
            }
        case .confirmOverwrite:
            card("Salvar por cima grava o seu texto e descarta a mudança feita fora do Filchr. Continuar?", tint: .warn) {
                TextActionButton(title: "Salvar por cima", prominent: true) { viewer.save(overwrite: true) }
                TextActionButton(title: "Cancelar", prominent: false) { viewer.cancelOverwrite() }
            }
        case .saveFailed(let why):
            card("Não foi possível salvar: \(why). Seu texto continua aqui.", tint: .bad) {
                TextActionButton(title: "Tentar de novo", prominent: true) { viewer.save() }
                TextActionButton(title: "Copiar texto", prominent: false) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(viewer.text, forType: .string) }
            }
        case .confirmLeave:
            card("Salvar alterações em \(viewer.target?.name ?? "este arquivo") antes de sair? As alterações não salvas serão perdidas.", tint: .ink2) {
                TextActionButton(title: "Salvar", prominent: true) { viewer.resolveLeave(.save) }
                TextActionButton(title: "Descartar", prominent: false) { viewer.resolveLeave(.discard) }
                TextActionButton(title: "Continuar editando", prominent: false) { viewer.resolveLeave(.keepEditing) }
            }
        }
    }

    private func note(_ text: String, tint: Color) -> some View {
        Text(text).font(.system(size: Typo.body)).foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 6)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func card<Actions: View>(_ text: String, tint: Color, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.primary)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) { actions(); Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(tint.opacity(0.35), lineWidth: 1))
    }

    // MARK: corpo

    @ViewBuilder private var content: some View {
        switch viewer.state {
        case .idle, .loading:
            centered("Carregando…", detail: nil, reveal: false)
        case .blocked(let b):
            let m = FilePresentation.message(for: b, name: viewer.target?.name ?? "")
            centered(m.title, detail: m.detail, reveal: m.canReveal)
        case .loaded:
            if let cmp = viewer.comparison { comparisonView(cmp) } else {
                FileEditorView(viewer: viewer, theme: theme, highlight: prefs.settings.editorSyntaxEnabled, onFocusChange: onFocusChange)
                    .background(theme.background.map { Color($0) } ?? Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.card))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            }
        }
    }

    /// O que está no disco (−) contra o seu texto (+), para decidir entre recarregar e salvar por cima.
    private func comparisonView(_ c: FileViewerStore.Comparison) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text("Disco (−) contra o seu texto (+)").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.secondary))
                Spacer()
                TextActionButton(title: "Voltar ao texto", prominent: false) { viewer.hideComparison() }
            }
            switch c {
            case .loading: centered("Comparando…", detail: nil, reveal: false)
            case .tooLarge: centered("Textos grandes demais para comparar aqui.", detail: "Use Recarregar ou Salvar por cima.", reveal: false)
            case .unavailable(let why): centered(why, detail: nil, reveal: false)
            case .ready(let f):
                if f.hunks.isEmpty { centered("Os textos são iguais.", detail: nil, reveal: false) }
                else { DiffLinesView(file: f) }
            }
        }
    }

    private func centered(_ title: String, detail: String?, reveal: Bool) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary))
            if let detail { Text(detail).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.center) }
            if reveal, let t = viewer.target {
                TextActionButton(title: "Revelar no Finder", prominent: false) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: t.root).appendingPathComponent(t.relative)])
                }.padding(.top, 4)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

/// Salvar (⌘S) ou, sem permissão de escrita, o motivo com o cadeado. Fica no cabeçalho do arquivo ou na barra de abas.
struct FileSaveButton: View {
    @ObservedObject var viewer: FileViewerStore
    var body: some View {
        if let why = viewer.readOnlyReason {
            Label(why, systemImage: "lock.fill").labelStyle(.titleAndIcon)
                .font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1)
        } else if viewer.state == .loaded && (viewer.isDirty || viewer.isSaving) {          // salvo e sem alteração, o botão não aparece (⌘S continua valendo)
            Text("● não salvo").font(.system(size: Typo.meta)).foregroundStyle(Color.warn).opacity(viewer.isSaving ? 0 : 1)
            Button { viewer.save() } label: {
                Text(viewer.isSaving ? "Salvando…" : "Salvar ⌘S").font(.system(size: Typo.meta, weight: .semibold))
                    .foregroundStyle(viewer.isDirty ? Color.black : .white.opacity(Ink.tertiary))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(viewer.isDirty ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor().disabled(!viewer.isDirty || viewer.isSaving)
            .accessibilityLabel("Salvar")
        }
    }
}
