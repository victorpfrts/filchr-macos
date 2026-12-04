import AppKit
import CoreImage

struct RGB: Equatable {
    var r: Double, g: Double, b: Double   // 0...1

    var hsv: (h: Double, s: Double, v: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6; if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    init(h: Double, s: Double, v: Double) {
        let c = v * s, x = c * (1 - abs((h * 6).truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Double, Double, Double)
        switch Int(h * 6) % 6 {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        self.init(r: r + m, g: g + m, b: b + m)
    }
}

extension RGB {
    static let vividBrightness = 0.8
    static let vividSaturation = 0.5

    /// Versão forte da cor, para elementos finos sobre o preto (barras de som, progresso): mais viva e clara,
    /// mantendo o tom. Cinzas continuam cinzas (sem tom para reforçar).
    var vivid: RGB {
        let (h, s, v) = hsv
        guard s >= 0.12 else { return RGB(r: max(r, 0.85), g: max(g, 0.85), b: max(b, 0.85)) }
        return RGB(h: h, s: min(1, max(s * 1.3, Self.vividSaturation)), v: max(v, Self.vividBrightness))
    }
}

/// Cor predominante de uma capa: a mais frequente entre as cores vivas. Cinzas, pretos e brancos não contam,
/// porque uma capa com moldura branca ou fundo preto não deve dar barras cinza.
/// A cor sai exata; só é clareada quando seria escura demais para ler sobre o fundo preto da pílula.
enum DominantColor {
    static let hueBins = 12
    static let minSaturation = 0.25
    static let minBrightness = 0.2
    static let floorBrightness = 0.5      // brilho mínimo da cor devolvida
    static let sampleSide = 32

    static func of(_ image: NSImage) -> RGB? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = sampleSide
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }
        let pixels = stride(from: 0, to: buf.count, by: 4).map { RGB(r: Double(buf[$0]) / 255, g: Double(buf[$0 + 1]) / 255, b: Double(buf[$0 + 2]) / 255) }
        return pick(from: pixels)
    }

    /// Pura, para testar sem imagens.
    static func pick(from pixels: [RGB]) -> RGB? {
        guard !pixels.isEmpty else { return nil }
        var weight = [Double](repeating: 0, count: hueBins)
        var sum = [RGB](repeating: RGB(r: 0, g: 0, b: 0), count: hueBins)
        for p in pixels {
            let (h, s, v) = p.hsv
            guard s >= minSaturation, v >= minBrightness else { continue }
            let bin = min(Int(h * Double(hueBins)), hueBins - 1)
            let w = 1 + 2 * s                       // cores mais vivas pesam mais
            weight[bin] += w
            sum[bin].r += p.r * w; sum[bin].g += p.g * w; sum[bin].b += p.b * w
        }
        let base: RGB
        if let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 0 {
            base = RGB(r: sum[best].r / weight[best], g: sum[best].g / weight[best], b: sum[best].b / weight[best])
        } else {   // capa sem cor (preto e branco): a média dos tons, clara
            let m = pixels.reduce(0) { $0 + ($1.r + $1.g + $1.b) / 3 } / Double(pixels.count)
            return RGB(r: max(m, 0.7), g: max(m, 0.7), b: max(m, 0.7))
        }
        let (h, s, v) = base.hsv
        return v >= floorBrightness ? base : RGB(h: h, s: s, v: floorBrightness)
    }
}

/// Fundo desfocado da capa: reduz a imagem, borra e devolve uma imagem pequena que a tela só amplia.
/// Feito uma vez por faixa, então tocar a música não custa desfoque a cada quadro.
enum ArtworkBlur {
    static let side: CGFloat = 96
    static let radius = 7.0

    static func make(from image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width > 0, cg.height > 0 else { return nil }
        let input = CIImage(cgImage: cg)
        let scale = side / CGFloat(max(cg.width, cg.height))
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: small.clampedToExtent(), kCIInputRadiusKey: radius])
        guard let out = blur?.outputImage?.cropped(to: small.extent) else { return nil }
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let result = ctx.createCGImage(out, from: small.extent) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    }
}
