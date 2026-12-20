import AppKit
import ApplicationServices

struct PaperChoice: Identifiable, Hashable {
    let id: String
    let name: String
    let paper: PMPaper
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct PrinterChoice: Identifiable, Hashable {
    let id: String          // identifiant de la file d'impression
    let name: String
    let isDefault: Bool
    let driver: PrinterDriver
    let papers: [PaperChoice]
    let defaultPaperID: String?
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Accès au système d'impression de macOS : imprimantes, papiers, zones imprimables réelles.
enum PrinterService {
    static func printers() -> [PrinterChoice] {
        var list: Unmanaged<CFArray>?
        guard PMServerCreatePrinterList(nil, &list) == noErr, let array = list?.takeRetainedValue() else { return [] }
        let types = printerTypes()
        return (0..<CFArrayGetCount(array)).compactMap { i -> PrinterChoice? in
            guard let raw = CFArrayGetValueAtIndex(array, i) else { return nil }
            let printer = PMPrinter(raw)
            guard let id = PMPrinterGetID(printer) as String?,
                  let name = PMPrinterGetName(printer) as String? else { return nil }
            var driver = PrinterDriver(ppd: ppdText(printer))
            // Le système connaît aussi les options installées (bac recto verso, par exemple).
            if let type = types[id] {
                driver.supportsDuplex = type & CUPS_PRINTER_DUPLEX.rawValue != 0
                driver.supportsColor = type & CUPS_PRINTER_COLOR.rawValue != 0
            }
            let papers = paperList(printer)
            return PrinterChoice(id: id, name: name, isDefault: PMPrinterIsDefault(printer), driver: driver, papers: papers,
                                 defaultPaperID: defaultPaper(papers, ppdKey: driver.defaultPageSize))
        }
    }

    /// Capacités annoncées par le système d'impression pour chaque file.
    private static func printerTypes() -> [String: UInt32] {
        var list: UnsafeMutablePointer<cups_dest_t>?
        let count = cupsGetDests(&list)
        defer { cupsFreeDests(count, list) }
        var result: [String: UInt32] = [:]
        for i in 0..<Int(count) {
            guard let dest = list?[i], dest.instance == nil, let name = dest.name,
                  let value = cupsGetOption("printer-type", dest.num_options, dest.options) else { continue }
            result[String(cString: name)] = UInt32(String(cString: value))
        }
        return result
    }

    /// Options transmises au pilote pour ces réglages.
    static func options(_ info: NSPrintInfo) -> String {
        var printer: PMPrinter?, raw: UnsafeMutablePointer<CChar>?
        guard PMSessionGetCurrentPrinter(OpaquePointer(info.pmPrintSession()), &printer) == noErr, let printer,
              PMPrintSettingsToOptionsWithPrinterAndPageFormat(OpaquePointer(info.pmPrintSettings()), printer,
                                                               OpaquePointer(info.pmPageFormat()), &raw) == noErr,
              let raw else { return "" }
        defer { free(raw) }
        return String(cString: raw)
    }

    /// En paysage, la feuille est pivotée d'un côté ou de l'autre selon le pilote.
    static func landscapeLeftLeads(printer: PrinterChoice?, paper: PaperChoice?) -> Bool {
        !options(printInfo(printer: printer, paper: paper, landscape: true)).contains("orientation-requested=4")
    }

    private static func defaultPaper(_ papers: [PaperChoice], ppdKey: String?) -> String? {
        // Le papier par défaut du système (A4 en France) prime, puis celui de l'imprimante.
        let size = NSPrintInfo().paperSize
        let match = papers.first { p in
            var w = 0.0, h = 0.0
            PMPaperGetWidth(p.paper, &w); PMPaperGetHeight(p.paper, &h)
            return abs(w - size.width) < 2 && abs(h - size.height) < 2 && margins(p.paper) != .zero
        }
        return match?.id ?? papers.first { $0.id == ppdKey }?.id ?? papers.first?.id
    }

    private static func margins(_ paper: PMPaper) -> CGRect {
        var m = PMPaperMargins()
        PMPaperGetMargins(paper, &m)
        return CGRect(x: m.left, y: m.bottom, width: m.right, height: m.top)
    }

    private static func paperList(_ printer: PMPrinter) -> [PaperChoice] {
        var list: Unmanaged<CFArray>?
        guard PMPrinterGetPaperList(printer, &list) == noErr, let array = list?.takeUnretainedValue() else { return [] }
        var seen = Set<String>()
        return (0..<CFArrayGetCount(array)).compactMap { i -> PaperChoice? in
            guard let raw = CFArrayGetValueAtIndex(array, i) else { return nil }
            let paper = PMPaper(raw)
            PMRetain(PMObject(paper))   // conservé tant que l'appli tourne
            var id: Unmanaged<CFString>?, name: Unmanaged<CFString>?
            guard PMPaperGetID(paper, &id) == noErr, let key = id?.takeUnretainedValue() as String?,
                  seen.insert(key).inserted else { return nil }
            PMPaperCreateLocalizedName(paper, printer, &name)
            var label = (name?.takeRetainedValue() as String?) ?? key
            if margins(paper) == .zero, !label.localizedCaseInsensitiveContains("sans"), !label.localizedCaseInsensitiveContains("borderless") { label += L(" (sans bordure)", " (borderless)") }
            return PaperChoice(id: key, name: label, paper: paper)
        }
    }

    private static func ppdText(_ printer: PMPrinter) -> String {
        var url: Unmanaged<CFURL>?
        guard PMPrinterCopyDescriptionURL(printer, kPMPPDDescriptionType as CFString, &url) == noErr,
              let path = url?.takeRetainedValue() as URL? else { return "" }
        return (try? String(contentsOf: path, encoding: .isoLatin1)) ?? ""
    }

    /// Réglages système pour un papier et un sens donnés, sans marge ajoutée.
    static func printInfo(printer: PrinterChoice?, paper: PaperChoice?, landscape: Bool) -> NSPrintInfo {
        let info = NSPrintInfo()
        if let printer, let p = NSPrinter(name: printer.name) { info.printer = p }
        if let paper {
            var format: PMPageFormat?
            if PMCreatePageFormatWithPMPaper(&format, paper.paper) == noErr, let format {
                PMCopyPageFormat(format, OpaquePointer(info.pmPageFormat()))
                info.updateFromPMPageFormat()
                PMRelease(PMObject(format))
            }
        }
        info.orientation = landscape ? .landscape : .portrait
        info.leftMargin = 0; info.rightMargin = 0; info.topMargin = 0; info.bottomMargin = 0
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.scalingFactor = 1
        return info
    }

    static func spec(printer: PrinterChoice?, paper: PaperChoice?) -> PaperSpec {
        let p = printInfo(printer: printer, paper: paper, landscape: false)
        let l = printInfo(printer: printer, paper: paper, landscape: true)
        return PaperSpec(portraitSize: p.paperSize, portraitPrintable: p.imageablePageBounds,
                         landscapeSize: l.paperSize, landscapePrintable: l.imageablePageBounds)
    }
}
