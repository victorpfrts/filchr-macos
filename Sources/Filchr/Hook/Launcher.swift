import Foundation

/// `Filchr claude [argumentos]` — abre o Claude Code com o canal do Filchr ligado, para o campo de texto
/// do notch funcionar nessa sessão, em qualquer terminal.
///
/// O servidor de canal é passado SÓ para esta sessão (`--mcp-config`), nunca na configuração global: uma sessão sem
/// a opção de canal descartaria as mensagens em silêncio, e o app não teria como saber. Assim, "tem canal" só é
/// verdade nas sessões abertas por aqui.
/// Durante a pré-visualização, um canal próprio precisa de `--dangerously-load-development-channels`, e o Claude mostra
/// um aviso de "desenvolvimento local" a cada abertura.
enum Launcher {
    static func run(args: [String]) -> Never {
        let real = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let bin = StableBinary.resolvedTarget() != nil ? StableBinary.linkURL.path : real
        let config = HookCommand.dir.appendingPathComponent("mcp.json")
        try? FileManager.default.createDirectory(at: HookCommand.dir, withIntermediateDirectories: true)
        let json: [String: Any] = ["mcpServers": ["filchr": ["command": bin, "args": ["channel"]]]]
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) { try? data.write(to: config) }

        let channelArgs = ["--mcp-config", config.path, "--dangerously-load-development-channels", "server:filchr"]
        // Com a persistência ligada a conversa nasce no ptyd e este terminal vira uma janela para ela: dá para fechar a janela, ou o Filchr assumir a conversa, sem encerrá-la.
        if PtyAttachCommand.shouldUsePtyd(), PtyAttachCommand.startClaude(claudeArgs: channelArgs + args) { exit(0) }          // startClaude só volta se não deu para usar o ptyd

        let argv = ["claude"] + channelArgs + args
        var cargs = argv.map { strdup($0) } + [nil]
        execvp("claude", &cargs)
        FileHandle.standardError.write(Data("não encontrei o comando `claude` no PATH\n".utf8))
        exit(127)
    }
}
