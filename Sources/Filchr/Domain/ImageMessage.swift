import Foundation

/// Imagem colada no campo de texto (um print), já salva em arquivo, à espera do envio.
struct PastedImage: Equatable {
    let path: String
    let thumbnail: Data?
}

enum ImageMessage {
    /// A imagem vai como um caminho de arquivo dentro da mensagem; o Claude a abre com a ferramenta de leitura.
    /// (Não dá para "colar" pelo canal: o Ctrl+V só existe na entrada de teclado do terminal.)
    static func compose(caption: String?, imagePaths: [String]) -> String {
        let text = (caption ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let markers = imagePaths.map { "[imagem anexada: \($0)]" }.joined(separator: "\n")
        if text.isEmpty { return "\(imagePaths.count == 1 ? "Veja esta imagem que anexei." : "Veja estas \(imagePaths.count) imagens que anexei.")\n\(markers)" }
        return "\(text)\n\n\(markers)"
    }
}
