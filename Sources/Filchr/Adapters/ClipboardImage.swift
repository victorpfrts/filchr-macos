import AppKit

/// Lê uma imagem da área de transferência (um print, por exemplo), sem alterá-la, e a salva em ~/.filchr/pastes.
enum ClipboardImage {
    static var folder: URL { HookCommand.dir.appendingPathComponent("pastes") }

    /// nil quando não há imagem, ou quando há texto junto (copiado de uma página): aí o ⌘V normal cola o texto.
    static func capture(_ pb: NSPasteboard = .general, into folder: URL = ClipboardImage.folder) -> PastedImage? {
        if pb.types?.contains(.string) == true { return nil }
        guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff), let image = NSImage(data: data),
              let png = pngData(image) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("print-\(UUID().uuidString.prefix(8)).png")
        guard (try? png.write(to: url)) != nil else { return nil }
        return PastedImage(path: url.path, thumbnail: thumbnail(of: image))
    }

    static func pngData(_ image: NSImage) -> Data? {
        image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    }

    static func thumbnail(of image: NSImage, height: CGFloat = 44) -> Data? {
        guard image.size.height > 0 else { return nil }
        let size = NSSize(width: max(1, height * image.size.width / image.size.height), height: height)
        let out = NSImage(size: size)
        out.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return pngData(out)
    }

    /// Apaga prints com mais de `days` dias (roda ao abrir o app).
    static func cleanOld(days: Int = 7, in folder: URL = ClipboardImage.folder) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            if d < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }
}
