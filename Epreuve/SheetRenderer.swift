import AppKit
import PDFKit

/// Dessine une face de feuille. L'aperçu ET l'impression passent par cette même fonction :
/// c'est ce qui garantit que l'écran montre exactement ce qui sortira.
enum SheetRenderer {
    static func draw(_ side: SheetSide, layout: SheetLayout, document: PDFDocument, in ctx: CGContext,
                     clipToPrintable: Bool = true) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if clipToPrintable { ctx.clip(to: layout.printable) }
        if layout.grayscale {
            // Fond blanc explicite : sans lui, la désaturation finale teinterait le papier à l'impression.
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(origin: .zero, size: layout.paperSize))
        }

        for p in side.placements {
            guard let page = document.page(at: p.source.pdfIndex) else { continue }
            ctx.saveGState()
            if clipToPrintable { ctx.clip(to: p.clip) }
            ctx.clip(to: p.frame)
            ctx.translateBy(x: p.frame.minX, y: p.frame.minY)
            if p.rotated {
                ctx.translateBy(x: p.frame.width, y: 0)
                ctx.rotate(by: .pi / 2)
            }
            ctx.scaleBy(x: p.scale, y: p.scale)
            ctx.translateBy(x: -p.source.region.minX, y: -p.source.region.minY)
            page.draw(with: .cropBox, to: ctx)
            ctx.restoreGState()

            if let tile = p.tile, layout.posterMarks { drawMarks(tile, p.clip, in: ctx) }
            if layout.drawBorders {
                ctx.setStrokeColor(gray: 0.4, alpha: 1)
                ctx.setLineWidth(0.5)
                ctx.stroke(p.frame.insetBy(dx: 0.25, dy: 0.25))
            }
        }
        if layout.grayscale {
            // Désature tout ce qui a été dessiné (mode « couleur » avec un gris neutre).
            ctx.setBlendMode(.saturation)
            ctx.setFillColor(gray: 0.5, alpha: 1)
            ctx.fill(CGRect(origin: .zero, size: layout.paperSize))
        }
    }

    /// Repères d'assemblage, dans les bandes recouvertes par la feuille suivante : invisibles une fois l'affiche collée.
    private static func drawMarks(_ tile: Tile, _ content: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineWidth(0.5)
        ctx.setStrokeColor(gray: 0.35, alpha: 1)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        func line(_ a: CGPoint, _ b: CGPoint) { ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath() }
        func label(_ text: String, _ center: CGPoint) {
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, min(9, tile.overlap * 0.4), nil)
            let string = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.2, alpha: 1)])
            let ct = CTLineCreateWithAttributedString(string)
            let b = CTLineGetBoundsWithOptions(ct, .useOpticalBounds)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: center.x - b.width / 2 - 2, y: center.y - b.height / 2, width: b.width + 4, height: b.height))
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: center.x - b.midX, y: center.y - b.midY)
            CTLineDraw(ct, ctx)
        }
        guard tile.overlap >= 8 else { return }
        if tile.column < tile.columns - 1 {
            let x = content.maxX - tile.overlap + 0.5
            line(CGPoint(x: x, y: content.minY), CGPoint(x: x, y: content.maxY))
            label(Tile.name(column: tile.column + 1, row: tile.row), CGPoint(x: content.maxX - tile.overlap / 2, y: content.midY))
        }
        if tile.row < tile.rows - 1 {
            let y = content.minY + tile.overlap - 0.5
            line(CGPoint(x: content.minX, y: y), CGPoint(x: content.maxX, y: y))
            label(Tile.name(column: tile.column, row: tile.row + 1), CGPoint(x: content.midX, y: content.minY + tile.overlap / 2))
        }
    }

    /// Image de la feuille (fond blanc) à l'échelle donnée.
    static func image(_ side: SheetSide, layout: SheetLayout, document: PDFDocument, pixelsPerPoint k: CGFloat,
                      clipToPrintable: Bool = true) -> CGImage? {
        let w = max(1, Int((layout.paperSize.width * k).rounded()))
        let h = max(1, Int((layout.paperSize.height * k).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: CGFloat(w) / layout.paperSize.width, y: CGFloat(h) / layout.paperSize.height)
        draw(side, layout: layout, document: document, in: ctx, clipToPrintable: clipToPrintable)
        return ctx.makeImage()
    }

    /// Vrai si du contenu visible (pas seulement du blanc) tombe hors de la zone imprimable.
    static func losesContent(_ side: SheetSide, layout: SheetLayout, document: PDFDocument) -> Bool {
        guard side.placements.contains(where: \.overflows) else { return false }
        // Une page plus grande que la feuille perd ce qui dépasse du papier : on dessine sur une toile élargie.
        let union = side.placements.reduce(CGRect(origin: .zero, size: layout.paperSize)) { $0.union($1.frame) }
        let k = min(1, 1200 / max(union.width, union.height))
        let w = Int(ceil(union.width * k)), h = Int(ceil(union.height * k))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                                space: CGColorSpaceCreateDeviceGray(),
                                                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: k, y: k)
        ctx.translateBy(x: -union.minX, y: -union.minY)
        draw(side, layout: layout, document: document, in: ctx, clipToPrintable: false)
        // On efface la zone imprimable : toute encre restante est perdue.
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(layout.printable.insetBy(dx: -1, dy: -1))
        guard let data = ctx.data else { return false }
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: ctx.bytesPerRow * h)
        return bytes.lazy.filter { $0 < 235 }.prefix(4).count == 4
    }
}

struct RenderedSide {
    var image: CGImage
    var losesContent: Bool
}

/// Rendu d'aperçu hors du fil principal, avec sa propre copie du document.
actor PreviewRenderer {
    private let document: PDFDocument
    init?(data: Data, password: String?) {
        guard let d = PDFDocument(data: data) else { return nil }
        if d.isLocked, let password { d.unlock(withPassword: password) }
        document = d
    }

    func thumbnail(_ source: SourcePage, maxPixels: CGFloat) -> CGImage? {
        let size = source.region.size
        guard size.width > 0, size.height > 0, !Task.isCancelled else { return nil }
        let frame = CGRect(origin: .zero, size: size)
        let layout = SheetLayout(paperSize: size, printable: frame, landscape: false, columns: 1, rows: 1, sides: [],
                                 drawBorders: false, grayscale: false, duplex: .off)
        let side = SheetSide(placements: [Placement(pageIndex: 0, source: source, frame: frame, clip: frame,
                                                    scale: 1, rotated: false)])
        return SheetRenderer.image(side, layout: layout, document: document,
                                   pixelsPerPoint: maxPixels / max(size.width, size.height))
    }

    func render(_ side: SheetSide, layout: SheetLayout, pixelsPerPoint: CGFloat) -> RenderedSide? {
        if Task.isCancelled { return nil }
        guard let image = SheetRenderer.image(side, layout: layout, document: document, pixelsPerPoint: pixelsPerPoint)
        else { return nil }
        return RenderedSide(image: image,
                            losesContent: SheetRenderer.losesContent(side, layout: layout, document: document))
    }
}
