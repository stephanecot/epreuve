import AppKit
import PDFKit
import ApplicationServices

/// Vue imprimée : une face de feuille par page, empilées verticalement.
final class SheetPrintView: NSView {
    let layout_: SheetLayout
    let sides: [SheetSide]
    let document: PDFDocument

    init(layout: SheetLayout, sides: [SheetSide], document: PDFDocument) {
        layout_ = layout
        self.sides = sides
        self.document = document
        super.init(frame: CGRect(x: 0, y: 0, width: layout.paperSize.width,
                                 height: layout.paperSize.height * CGFloat(max(1, sides.count))))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: sides.count)
        return true
    }
    override func rectForPage(_ page: Int) -> NSRect {
        layout_.printable.offsetBy(dx: 0, dy: CGFloat(page - 1) * layout_.paperSize.height)
    }
    /// Sans cela, macOS cale la page sur le coin de la zone imprimable et décale tout de quelques millimètres.
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { layout_.printable.origin }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, side) in sides.enumerated() {
            let rect = rectForPage(i + 1)
            guard rect.insetBy(dx: 1, dy: 1).intersects(dirtyRect) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: 0, y: CGFloat(i) * layout_.paperSize.height)
            SheetRenderer.draw(side, layout: layout_, document: document, in: ctx)
            ctx.restoreGState()
        }
    }
}

enum PrintJob {
    /// Rectos d'un recto verso manuel, toutes copies à la suite.
    static func fronts(_ layout: SheetLayout, copies: Int) -> [SheetSide] {
        let one = stride(from: 0, to: layout.sides.count, by: 2).map { layout.sides[$0] }
        return Array(repeating: one, count: copies).flatMap { $0 }
    }

    /// `sides` : faces imprimées une à une (recto verso manuel) ; nil = tout le document, recto verso compris.
    static func operation(layout: SheetLayout, document: PDFDocument, printer: PrinterChoice?, paper: PaperChoice?,
                          copies: Int, quality: String? = nil, sides: [SheetSide]? = nil, title: String, saveTo url: URL? = nil) -> NSPrintOperation {
        let info = PrinterService.printInfo(printer: printer, paper: paper, landscape: layout.landscape)
        let settings = OpaquePointer(info.pmPrintSettings()) as PMPrintSettings
        var duplex = PMDuplexMode(kPMDuplexNone)
        if sides == nil, layout.duplex != .off, printer?.driver.supportsDuplex == true {
            duplex = PMDuplexMode(layout.bindsOnLongEdge ? kPMDuplexNoTumble : kPMDuplexTumble)
        }
        PMSetDuplex(settings, duplex)
        PMSetCopies(settings, UInt32(max(1, copies)), false)
        PMSetCollate(settings, true)
        if layout.grayscale {
            PMPrintSettingsSetValue(settings, "print-color-mode" as CFString, "monochrome" as CFString, false)
            if let gray = printer?.driver.grayChoice {
                PMPrintSettingsSetValue(settings, "ColorModel" as CFString, gray as CFString, false)
            }
        }
        if let option = printer?.driver.quality {
            let choice = option.choices.first { $0.id == quality }?.id ?? option.defaultChoice
            PMPrintSettingsSetValue(settings, option.keyword as CFString, choice as CFString, false)
            if option.keyword == "cupsPrintQuality", let ipp = ["Draft": "3", "Normal": "4", "High": "5"][choice] {
                PMPrintSettingsSetValue(settings, "print-quality" as CFString, ipp as CFString, false)
            }
        }
        info.updateFromPMPrintSettings()
        if let url {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        }
        let view = SheetPrintView(layout: layout, sides: sides ?? layout.sides, document: document)
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = url == nil
        op.jobTitle = title
        return op
    }
}
