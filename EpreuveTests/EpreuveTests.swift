import AppKit
import PDFKit
import SwiftUI
import XCTest
@testable import Epreuve

@MainActor
final class EpreuveTests: XCTestCase {
    /// Les textes attendus sont en français, quelle que soit la langue du Mac.
    override func setUp() { super.setUp(); Language.override = .french }
    override func tearDown() { Language.override = nil; super.tearDown() }

    func testLanguages() async throws {
        Language.override = nil
        print("LANGUE", UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? [], Language.current)
        XCTAssertEqual(Language.current == .french, UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first?.hasPrefix("fr") == true)
        XCTAssertEqual(Set(Bundle.main.localizations).intersection(["fr", "en"]), ["fr", "en"])
        let offered = ["en", "fr"]
        for (mac, expected) in [("fr-FR", "fr"), ("fr-CA", "fr"), ("en-GB", "en"), ("de-DE", "en")] {
            XCTAssertEqual(Bundle.preferredLocalizations(from: offered, forPreferences: [mac]).first, expected)
        }
        Language.override = .english
        XCTAssertEqual(DocumentInfo.sizeName(CGSize(width: 842, height: 595)), "A4 landscape (29.7 × 21 cm)")
        XCTAssertEqual(DocumentInfo.sizeName(CGSize(width: 612, height: 792)), "US Letter portrait (21.6 × 27.9 cm)")
        XCTAssertEqual(layout([a4, a4, a4, a4]) { $0.pagesPerSheet = 4 }.sides.map(\.pageNames), ["pages 1 to 4"])
        let driver = PrinterDriver(ppd: """
            *OpenUI *cupsPrintQuality/Quality: PickOne
            *DefaultcupsPrintQuality: Normal
            *cupsPrintQuality Draft/Draft: ""
            *fr.cupsPrintQuality Draft/Brouillon: ""
            *cupsPrintQuality Normal/Normal: ""
            *CloseUI: *cupsPrintQuality
            """)
        XCTAssertEqual(driver.quality?.title, "Quality")
        XCTAssertEqual(driver.quality?.choices.map(\.label), ["Draft", "Normal"])
        XCTAssertTrue(try XCTUnwrap(Calibration.page(size: a4)?.page(at: 0)?.string).contains("TOP"))

        // Captures en anglais, aussi utilisées dans la présentation du projet.
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("sample.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open(source)
        func shot(_ name: String, _ root: some View, _ size: CGSize?) async throws {
            let view = NSHostingView(rootView: root.environmentObject(model).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size ?? view.fittingSize),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            let image = await settled(view)
            try XCTUnwrap(image).representation(using: .png, properties: [:])?
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-en-\(name).png"))
        }
        let window = CGSize(width: 1180, height: 1240)
        model.settings.duplex = .book
        try await shot("preview", ContentView(), window)
        let duplex = ManualDuplex(layout: try XCTUnwrap(model.layout), copies: 1, driverReverses: true, path: .smartTank)
        try await shot("two-sided", FlipGuide(duplex: duplex, renderer: try XCTUnwrap(model.thumbnailRenderer)), nil)
        var check = duplex
        check.trialSent()
        try await shot("check", FlipGuide(duplex: check, renderer: try XCTUnwrap(model.thumbnailRenderer)), nil)
        for printed in [false, true] {
            try await shot("setup\(printed ? 2 : 1)", CalibrationView(calibration: .constant(Calibration(next: .print, printed: printed))), nil)
        }
        model.settings.duplex = .off
        model.settings.poster = .sheets
        model.settings.posterSheets = 3
        try await shot("poster", ContentView(), window)
        try await shot("info", DocumentInfoView(info: try XCTUnwrap(model.info)), nil)
    }

    private let a4 = CGSize(width: 595, height: 842)

    private func layout(_ sizes: [CGSize], _ change: (inout PrintSettings) -> Void = { _ in }) -> SheetLayout {
        var s = PrintSettings(); change(&s)
        return LayoutEngine.makeLayout(pageSizes: sizes, paper: .a4, settings: s)
    }

    func testRange() {
        XCTAssertEqual(LayoutEngine.parseRange("1-3, 5", pageCount: 9), [0, 1, 2, 4])
        XCTAssertEqual(LayoutEngine.parseRange("8-", pageCount: 9), [7, 8])
        XCTAssertEqual(LayoutEngine.parseRange("", pageCount: 2), [0, 1])
        for bad in ["0", "10", "3-1", "a", "-", "1-2-3", ","] {
            XCTAssertNil(LayoutEngine.parseRange(bad, pageCount: 9), bad)
        }
    }

    func testOrientationAndGrid() {
        XCTAssertFalse(layout([a4]).landscape)
        XCTAssertTrue(layout([CGSize(width: 960, height: 540)]).landscape)
        let two = layout([a4, a4, a4]) { $0.pagesPerSheet = 2 }
        XCTAssertTrue(two.landscape)
        XCTAssertEqual([two.columns, two.rows, two.sides.count], [2, 1, 2])
        XCTAssertEqual(layout([a4, a4, CGSize(width: 842, height: 595)]).sides.map { $0.placements[0].rotated },
                       [false, false, true])
    }

    func testFitStaysPrintableAndActualSizeOverflows() {
        for n in [1, 2, 4, 6, 9] {
            for side in layout(Array(repeating: a4, count: 10), { $0.pagesPerSheet = n }).sides {
                XCTAssertFalse(side.placements.contains(where: \.overflows))
            }
        }
        let p = layout([a4]) { $0.scaleMode = .actual }.sides[0].placements[0]
        XCTAssertEqual(p.scale, 1)
        XCTAssertTrue(p.overflows)
    }

    func testDuplexBindingAndManualBacks() {
        XCTAssertTrue(layout([a4]) { $0.duplex = .book }.bindsOnLongEdge)
        XCTAssertFalse(layout([a4]) { $0.duplex = .book; $0.orientation = .landscape }.bindsOnLongEdge)
        XCTAssertTrue(layout([a4]) { $0.duplex = .notepad; $0.orientation = .landscape }.bindsOnLongEdge)
        let l = layout([a4, a4, a4]) { $0.duplex = .book }
        XCTAssertEqual(l.sheetCount, 2)
        XCTAssertEqual(PrintJob.fronts(l, copies: 1).map { $0.placements[0].pageIndex }, [0, 2])
    }

    /// Le cœur de l'appli : le flux produit par le système d'impression doit être identique à l'aperçu.
    func testPrintedOutputMatchesPreview() throws {
        let doc = try XCTUnwrap(PDFDocument(data: Self.samplePDF()))
        let sizes = (0..<doc.pageCount).map { i -> CGSize in
            let p = doc.page(at: i)!, b = p.bounds(for: .cropBox).size
            return p.rotation % 180 == 0 ? b : CGSize(width: b.height, height: b.width)
        }
        let printer = PrinterService.printers().first(where: \.isDefault)
        let paper = printer?.papers.first { $0.id == printer?.defaultPaperID }
        let spec = PrinterService.spec(printer: printer, paper: paper)
        print("SPEC", printer?.name ?? "-", paper?.name ?? "-", printer?.driver.supportsDuplex ?? false, spec)

        let cases: [(String, (inout PrintSettings) -> Void)] = [
            ("auto", { _ in }), ("paysage", { $0.orientation = .landscape }), ("portrait", { $0.orientation = .portrait }),
            ("reelle", { $0.scaleMode = .actual }), ("150", { $0.scaleMode = .custom; $0.customPercent = 150 }),
            ("marges", { $0.marginMM = 25 }), ("2par", { $0.pagesPerSheet = 2; $0.drawBorders = true }),
            ("4par", { $0.pagesPerSheet = 4 }), ("gris", { $0.grayscale = true }), ("livre", { $0.duplex = .book }),
            ("separees", { $0.splitSpreads = true }), ("ordre", { $0.order = [3, 1, 4, 0, 2]; $0.duplex = .book }), ("affiche", { $0.poster = .sheets }), ("affiche-reelle", { $0.poster = .actual; $0.marginMM = 60; $0.grayscale = true }),
            ("separees2", { $0.splitSpreads = true; $0.pagesPerSheet = 2 }),
        ]
        for (name, change) in cases {
            var s = PrintSettings(); change(&s)
            let l = LayoutEngine.makeLayout(pageSizes: sizes, paper: spec, settings: s)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-\(name).pdf")
            try? FileManager.default.removeItem(at: url)
            XCTAssertTrue(PrintJob.operation(layout: l, document: doc, printer: printer, paper: paper, copies: 1, title: "test", saveTo: url).run(), name)
            let out = try XCTUnwrap(PDFDocument(url: url), name)
            XCTAssertEqual(out.pageCount, l.sides.count, name)
            for i in 0..<out.pageCount {
                let page = out.page(at: i)!
                let box = page.bounds(for: .mediaBox)
                let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
                XCTAssertEqual(size.width, l.paperSize.width, accuracy: 1, name)
                XCTAssertEqual(size.height, l.paperSize.height, accuracy: 1, name)
                let preview = SheetRenderer.image(l.sides[i], layout: l, document: doc, pixelsPerPoint: 1)!
                let whole = SheetLayout(paperSize: l.paperSize, printable: CGRect(origin: .zero, size: l.paperSize),
                                        landscape: l.landscape, columns: 1, rows: 1, sides: [], drawBorders: false,
                                        grayscale: false, duplex: .off)
                let frame = CGRect(origin: .zero, size: size)
                let side = SheetSide(placements: [Placement(pageIndex: i, source: SourcePage(pdfIndex: i, region: frame), frame: frame, clip: frame, scale: 1, rotated: false)])
                let printed = SheetRenderer.image(side, layout: whole, document: out, pixelsPerPoint: 1)!
                let d = Self.difference(preview, printed)
                for (kind, image) in [("apercu", preview), ("imprime", printed)] {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-\(name)-\(i + 1)-\(kind).png")
                    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
                }
                print("DIFF", name, i, d)
                XCTAssertLessThan(d, 0.01, "\(name), face \(i + 1)")
            }
        }
    }

    /// Ouvre l'interface complète hors écran avec plusieurs réglages et enregistre des captures à relire.
    func testInterfaceSnapshots() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-ui.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open(source)
        XCTAssertNil(model.errorMessage)
        let saved = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-simulation.pdf")
        try? FileManager.default.removeItem(at: saved)
        XCTAssertTrue(model.save(to: saved))
        XCTAssertEqual(PDFDocument(url: saved)?.pageCount, 5)
        let view = NSHostingView(rootView: ContentView().environmentObject(model))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 1180, height: 1000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        let states: [(String, (inout PrintSettings) -> Void)] = [
            ("livre", { $0.duplex = .book }), ("calepin-paysage", { $0.duplex = .notepad; $0.orientation = .landscape }),
            ("reelle", { $0.scaleMode = .actual }), ("affiche", { $0.poster = .sheets; $0.posterSheets = 3 }), ("4par-gris", { $0.pagesPerSheet = 4; $0.grayscale = true; $0.drawBorders = true }),
        ]
        for (name, change) in states {
            var s = PrintSettings(); change(&s)
            model.settings = s
            let image = await settled(view)
            let rep = try XCTUnwrap(image)
            try rep.representation(using: .png, properties: [:])?
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-ui-\(name).png"))
        }
    }

    func testSpreads() {
        // Livret : couvertures carrées, doubles pages deux fois plus larges.
        let single = CGSize(width: 708, height: 708), double = CGSize(width: 1417, height: 708)
        let booklet = [single] + Array(repeating: double, count: 11) + [single]
        XCTAssertEqual(SourcePage.certainSpreads(booklet).count, 11)
        let l = layout(booklet) { $0.splitSpreads = true }
        XCTAssertEqual(l.sides.count, 24)
        XCTAssertEqual(l.sides[1].placements[0].source.region.minX, 0)
        XCTAssertEqual(l.sides[2].placements[0].source.region.minX, 708.5)
        XCTAssertEqual(layout(booklet) { $0.splitSpreads = true; $0.rangeText = "3" }.sides[0].placements[0].source.pdfIndex, 1)
        // Un diaporama n'est jamais découpé d'office.
        XCTAssertTrue(SourcePage.certainSpreads([CGSize(width: 960, height: 540)]).isEmpty)
        XCTAssertTrue(SourcePage.spreadIndexes([a4]).isEmpty)
    }

    func testExcludedPages() {
        func pages(_ l: SheetLayout) -> [Int] { l.sides.flatMap { $0.placements.map(\.pageIndex) } }
        let five = Array(repeating: a4, count: 5)
        XCTAssertEqual(pages(layout(five) { $0.excluded = [1, 3] }), [0, 2, 4])
        XCTAssertEqual(pages(layout(five) { $0.excluded = [1]; $0.rangeText = "1-3" }), [0, 2])
        XCTAssertEqual(layout(five) { $0.excluded = [0, 1]; $0.duplex = .book }.sheetCount, 2)
        XCTAssertTrue(layout(five) { $0.excluded = Set(0..<5) }.sides.isEmpty)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-ui.pdf")
        try? Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open(source)
        model.settings.duplex = .book
        model.exclude(model.layout!.sides[0..<2])
        XCTAssertEqual(model.settings.excluded, [0, 1])
        model.toggleExcluded(0)
        XCTAssertEqual(pages(model.layout!), [0, 2, 3, 4])
        model.settings.splitSpreads.toggle()
        XCTAssertTrue(model.settings.excluded.isEmpty)
        model.settings.excluded = Set(0..<model.pageCount)
        XCTAssertFalse(model.canPrint)
    }

    /// Les options réellement transmises au pilote, lues sans lancer d'impression.
    func testDriverOptions() throws {
        guard let printer = PrinterService.printers().first(where: \.isDefault) else { throw XCTSkip("pas d'imprimante") }
        let paper = printer.papers.first { $0.id == printer.defaultPaperID }
        let doc = try XCTUnwrap(PDFDocument(data: Self.samplePDF()))
        for quality in try XCTUnwrap(printer.driver.quality).choices.map(\.id) {
            for gray in [false, true] {
                let op = PrintJob.operation(layout: layout([a4]) { $0.grayscale = gray }, document: doc, printer: printer,
                                            paper: paper, copies: 2, quality: quality, title: "test")
                let options = PrinterService.options(op.printInfo)
                print("OPTIONS", quality, gray, options)
                XCTAssertTrue(options.contains("\(printer.driver.quality!.keyword)=\(quality)"))
                XCTAssertEqual(options.contains("ColorModel=Gray"), gray)
            }
        }
    }

    func testDocumentInfo() throws {
        XCTAssertEqual(DocumentInfo.sizeName(CGSize(width: 595, height: 842)), "A4 portrait (21 × 29,7 cm)")
        XCTAssertEqual(DocumentInfo.sizeName(CGSize(width: 842, height: 595)), "A4 paysage (29,7 × 21 cm)")
        XCTAssertEqual(DocumentInfo.sizeName(CGSize(width: 708.661, height: 708.661)), "25 × 25 cm")
        let doc = try XCTUnwrap(PDFDocument(data: Self.samplePDF()))
        doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Mon titre", PDFDocumentAttribute.authorAttribute: " ",
                                  PDFDocumentAttribute.keywordsAttribute: ["a", "b"]]
        let info = DocumentInfo(document: doc, sizes: [a4, a4], byteCount: 2_500_000, url: URL(fileURLWithPath: "/tmp/x.pdf"))
        XCTAssertTrue(info.summary.hasPrefix("2 pages · A4 portrait"), info.summary)
        XCTAssertTrue(info.summary.contains("2,5"), info.summary)
        XCTAssertEqual(info.metadata.first { $0.label == "Titre" }?.value, "Mon titre")
        XCTAssertEqual(info.metadata.first { $0.label == "Mots-clés" }?.value, "a, b")
        XCTAssertNil(info.metadata.first { $0.label == "Auteur" })
    }

    /// Imprimante simulée, feuille par feuille, pour les 32 trajets de papier possibles.
    /// En suivant le guide, chaque verso doit tomber au dos de la bonne page, dans le bon sens.
    func testManualDuplexOnAnyPrinter() {
        struct Sheet { var recto: Int?, rectoOnA = true, headAtX = true; var verso: Int??, versoOnA = false, versoHeadAtX = true }
        for bits in 0..<32 {
            let path = PaperPath(tray: bits & 16 == 0 ? .upright : .drawer, printsOnVisibleSide: bits & 1 != 0,
                                 topEntersFirst: bits & 2 != 0, outputFaceUp: bits & 4 != 0, picksFromBack: bits & 8 != 0)
            for (duplex, orientation) in [(DuplexMode.book, OrientationChoice.portrait), (.notepad, .portrait),
                                          (.book, .landscape), (.notepad, .landscape)] {
                for driverReverses in [true, false] {
                    for leftLeads in [true, false] {
                        for (count, copies) in [(4, 1), (5, 2)] {
                            let l = layout(Array(repeating: a4, count: count)) { $0.duplex = duplex; $0.orientation = orientation }
                            let page: (SheetSide) -> Int? = { $0.placements.first?.pageIndex }
                            var job = PrintJob.fronts(l, copies: copies).map(page)
                            if driverReverses { job.reverse() }
                            // Feuille vierge chargée face A visible, bord X au repère.
                            let stack = job.map { Sheet(recto: $0, rectoOnA: path.printsOnVisibleSide, headAtX: path.topEntersFirst) }
                            let output = Array(stack.reversed())     // du dessus vers le dessous
                            var m = ManualDuplex(layout: l, copies: copies, driverReverses: driverReverses, path: path,
                                                 landscapeLeftLeads: leftLeads)
                            XCTAssertEqual(page(m.front(m.topAsPrinted)), output[0].recto)
                            // L'utilisateur suit le guide : retourner ou non, puis placer le bord demandé au repère.
                            var tray = m.flips ? Array(output.reversed()) : output
                            let rectoVisible = path.outputFaceUp != m.flips
                            XCTAssertEqual(page(m.front(m.topOnceLoaded)), tray[0].recto)
                            let head: PageEdge = orientation == .portrait ? .top : leftLeads ? .left : .right
                            let headAtMark = m.edge == head
                            if path.picksFromBack { tray.reverse() }  // ordre de prise
                            var backs = m.job(m.nextTrial).map(page)
                            if driverReverses { backs.reverse() }
                            m.trialSent()
                            let rest = m.job(m.pending).map(page)
                            backs += driverReverses ? rest.reversed() : rest
                            XCTAssertEqual(backs.count, tray.count)
                            for i in tray.indices {
                                let recto = tray[i].recto!
                                XCTAssertEqual(backs[i], recto + 1 < count ? recto + 1 : nil, "\(path)")
                                // Face imprimée au second passage : jamais celle du recto.
                                XCTAssertNotEqual(path.printsOnVisibleSide, rectoVisible, "\(path)")
                                // Tête du verso par rapport à celle du recto.
                                let versoHeadAtMark = path.topEntersFirst
                                XCTAssertEqual(versoHeadAtMark == headAtMark, l.bindsOnLongEdge, "\(path)")
                            }
                        }
                    }
                }
            }
        }
    }

    /// Cas réel du 20 décembre 2026 : livret de 24 pages, la HP reprend la pile par le fond.
    func testSmartTankBooklet() {
        let l = layout(Array(repeating: a4, count: 24)) { $0.duplex = .book }
        func backs(_ path: PaperPath) -> [Int: Int] {       // page recto : page verso
            let m = ManualDuplex(layout: l, copies: 1, driverReverses: true, path: path)
            let printed = Array(m.job(m.pending).reversed()).map { $0.placements[0].pageIndex + 1 }
            return Dictionary(uniqueKeysWithValues: zip(stride(from: 1, to: 24, by: 2), printed))   // la feuille de la page 1 part en premier
        }
        XCTAssertEqual(backs(PaperPath())[1], 24, "l'erreur constatée")
        XCTAssertEqual(backs(.smartTank), Dictionary(uniqueKeysWithValues: stride(from: 1, to: 24, by: 2).map { ($0, $0 + 1) }))
        // Rattrapage : seulement les feuilles 13 à 23, encore vierges au dos.
        let rest = layout(Array(repeating: a4, count: 24)) { $0.duplex = .book; $0.rangeText = "13-24" }
        let m = ManualDuplex(layout: rest, copies: 1, driverReverses: true, path: .smartTank)
        XCTAssertEqual(m.pages([m.nextTrial[0]]), "13, 14")
        XCTAssertEqual(PaperPath.known(model: "HP Smart Tank 5100 series-AirPrint"), .smartTank)
    }

    func testManualDuplexCorrections() {
        let l = layout(Array(repeating: a4, count: 8)) { $0.duplex = .book }
        func start() -> ManualDuplex {
            var m = ManualDuplex(layout: l, copies: 1, driverReverses: true, path: PaperPath())
            XCTAssertEqual(m.pending, [3, 2, 1, 0])
            XCTAssertEqual(m.edge, .top)
            m.trialSent()
            return m
        }
        var m = start(); m.correct(.upsideDown)
        XCTAssertEqual(m.edge, .bottom)
        XCTAssertEqual(m.pending, [2, 1, 0])
        XCTAssertEqual(m.pages(m.spoiled), "7, 8")
        m = start(); m.correct(.wrongFace)
        XCTAssertEqual(m.pending, [0, 1, 2])
        XCTAssertFalse(m.path.printsOnVisibleSide)
        m = start(); m.correct(.wrongPage)      // en fait, la feuille 1 a été prise
        XCTAssertEqual(m.spoiled, [0])
        XCTAssertEqual(m.pending, [1, 2, 3])
        // Le trajet corrigé donne directement la bonne consigne la fois suivante.
        XCTAssertEqual(ManualDuplex(layout: l, copies: 1, driverReverses: true, path: m.path).pending, [0, 1, 2, 3])
        XCTAssertNil(PaperPath.known(model: "Brother HL-L2310D"))
        XCTAssertNotNil(PaperPath.known(model: "HP Smart Tank 5100 series-AirPrint"))
    }

    func testDriversOfOtherBrands() throws {
        // Mots-clés propres à chaque marque.
        let epson = PrinterDriver(ppd: """
            *NickName: "EPSON ET-2850"
            *ColorDevice: True
            *OpenUI *EPIJ_Qual/Print Quality: PickOne
            *DefaultEPIJ_Qual: 302
            *EPIJ_Qual 301/Draft: ""
            *EPIJ_Qual 302/Normal: ""
            *fr.EPIJ_Qual 302/Standard: ""
            *EPIJ_Qual 305/Fine: ""
            *CloseUI: *EPIJ_Qual
            """)
        XCTAssertEqual(epson.quality?.keyword, "EPIJ_Qual")
        XCTAssertEqual(epson.quality?.choices.map(\.label), ["Draft", "Standard", "Fine"])
        XCTAssertEqual(epson.quality?.defaultChoice, "302")
        XCTAssertFalse(epson.supportsDuplex); XCTAssertNil(epson.grayChoice)
        let laser = PrinterDriver(ppd: """
            *ModelName: "Laser XY"
            *ColorDevice: False
            *DefaultOutputOrder: Normal
            *OpenUI *EFDuplex/Duplex: PickOne
            *DefaultEFDuplex: None
            *EFDuplex None/Off: ""
            *EFDuplex DuplexNoTumble/Long: ""
            *EFDuplex DuplexTumble/Short: ""
            *CloseUI: *EFDuplex
            *OpenUI *Resolution/Output Resolution: PickOne
            *DefaultResolution: 600dpi
            *Resolution 600dpi/600 dpi: ""
            *Resolution 1200dpi/1200 dpi: ""
            *CloseUI: *Resolution
            """)
        XCTAssertTrue(laser.supportsDuplex); XCTAssertFalse(laser.supportsColor); XCTAssertFalse(laser.reversesOutput)
        XCTAssertEqual(laser.quality?.title, "Résolution")
        XCTAssertNil(PrinterDriver(ppd: "").quality)
        // Pilotes fournis avec macOS, si leur dossier est indiqué.
        guard let dir = ProcessInfo.processInfo.environment["EPREUVE_PPD"] else { return }
        for name in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where name.hasSuffix(".ppd") {
            let text = try String(contentsOfFile: dir + "/" + name, encoding: .isoLatin1), d = PrinterDriver(ppd: text)
            print("PILOTE", name, "|", d.model, "| recto verso", d.supportsDuplex, "| couleur", d.supportsColor, "| inversé", d.reversesOutput,
                  "|", d.quality.map { "\($0.keyword) \($0.choices.map(\.label)) défaut \($0.defaultChoice)" } ?? "-")
            XCTAssertFalse(d.model.isEmpty, name)
            XCTAssertNotNil(d.defaultPageSize, name)
            if let q = d.quality { XCTAssertTrue(q.choices.contains { $0.id == q.defaultChoice }, name) }
            XCTAssertEqual(d.supportsDuplex, text.contains("DuplexNoTumble"), name)
        }
    }

    /// Sans aucune imprimante : aperçu et simulation fonctionnent, sortie identique.
    func testWithoutPrinterAndMonochrome() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-sans.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel(printers: [])
        model.open(source)
        let l = try XCTUnwrap(model.layout)
        XCTAssertGreaterThan(l.printable.width, 400)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-sans-sortie.pdf")
        try? FileManager.default.removeItem(at: out)
        XCTAssertTrue(model.save(to: out))
        let printed = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(printed.pageCount, 5)
        var plain = l
        plain.printable = CGRect(origin: .zero, size: l.paperSize)
        for i in 0..<5 {
            let side = SheetSide(placements: [Placement(pageIndex: i, source: SourcePage(pdfIndex: i, region: plain.printable),
                                                        frame: plain.printable, clip: plain.printable, scale: 1, rotated: false)])
            XCTAssertLessThan(Self.difference(SheetRenderer.image(l.sides[i], layout: l, document: model.document!, pixelsPerPoint: 1)!,
                                              SheetRenderer.image(side, layout: plain, document: printed, pixelsPerPoint: 1)!), 0.01)
        }
        // Imprimante noir et blanc : l'aperçu passe en gris tout seul.
        let mono = PrinterChoice(id: "mono", name: "Mono", isDefault: true, driver: PrinterDriver(ppd: "*ColorDevice: False"),
                                 papers: [], defaultPaperID: nil)
        let gray = AppModel(printers: [mono])
        gray.open(source)
        XCTAssertFalse(gray.supportsColor)
        XCTAssertEqual(gray.layout?.grayscale, true)
        gray.settings.duplex = .book
        XCTAssertTrue(gray.manualDuplex)
        XCTAssertNil(gray.paperPath, "modèle inconnu : page de réglage d'abord")
    }

    func testFlipGuideSnapshots() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-guide.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open(source)
        if let path = ProcessInfo.processInfo.environment["EPREUVE_PDF"] { model.open(URL(fileURLWithPath: path)) }
        let laser = PaperPath(tray: .drawer, printsOnVisibleSide: false, topEntersFirst: false, outputFaceUp: false)
        for (name, duplex, orientation, check, path) in [("livre", DuplexMode.book, OrientationChoice.auto, false, PaperPath.smartTank),
                                                         ("controle", .book, .auto, true, PaperPath.smartTank),
                                                         ("paysage", .book, .landscape, false, PaperPath.smartTank),
                                                         ("tiroir", .book, .auto, false, laser)] {
            model.settings.duplex = duplex
            model.settings.orientation = orientation
            var m = ManualDuplex(layout: try XCTUnwrap(model.layout), copies: 1, driverReverses: path == PaperPath.smartTank, path: path)
            if check { m.trialSent() }
            let view = NSHostingView(rootView: FlipGuide(duplex: m, renderer: try XCTUnwrap(model.thumbnailRenderer))
                .environmentObject(model).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: view.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            let image = await settled(view)
            let rep = try XCTUnwrap(image)
            try rep.representation(using: .png, properties: [:])?
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-guide-\(name).png"))
        }
        let page = try XCTUnwrap(Calibration.page(size: CGSize(width: 595, height: 842)))
        XCTAssertTrue(page.page(at: 0)!.string!.contains("HAUT"))
        for printed in [false, true] {
            let view = NSHostingView(rootView: CalibrationView(calibration: .constant(Calibration(next: .print, printed: printed)))
                .environmentObject(model).background(Color(nsColor: .windowBackgroundColor)))
            view.frame = CGRect(origin: .zero, size: view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(capture(view))
            try rep.representation(using: .png, properties: [:])?
                .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-reglage-\(printed ? 2 : 1).png"))
        }
    }

    private func capture(_ view: NSView) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Capture la vue dès que son contenu ne bouge plus (trois images identiques de suite).
    private func settled(_ view: NSView) async -> NSBitmapImageRep? {
        var last = capture(view)
        var same = 0
        var tries = 0
        while same < 3 && tries < 60 {
            try? await Task.sleep(for: .milliseconds(200))
            let next = capture(view)
            same = next?.tiffRepresentation == last?.tiffRepresentation ? same + 1 : 0
            last = next
            tries += 1
        }
        return last
    }

    /// Une fois les feuilles coupées et collées, on doit retrouver la page entière, sans trou ni décalage.
    func testPosterReassembles() throws {
        let doc = try XCTUnwrap(PDFDocument(data: Self.samplePDF()))
        for (mode, orientation) in [(PosterMode.sheets, OrientationChoice.portrait), (.sheets, .landscape), (.actual, .auto)] {
            var l = layout([a4]) { $0.poster = mode; $0.posterSheets = 3; $0.orientation = orientation; $0.marginMM = mode == .actual ? 50 : 0 }
            l.posterMarks = false
            let first = l.sides[0].placements[0], tile = try XCTUnwrap(first.tile)
            XCTAssertEqual(l.sides.count, tile.columns * tile.rows)
            XCTAssertGreaterThan(l.sides.count, 3)
            let k: CGFloat = 1
            let W = Int(first.frame.width * k), H = Int(first.frame.height * k)
            func canvas() -> CGContext {
                let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.setFillColor(gray: 0, alpha: 1)      // un trou resterait noir
                c.fill(CGRect(x: 0, y: 0, width: W, height: H))
                return c
            }
            let assembled = canvas(), whole = canvas()
            for side in l.sides {
                let p = side.placements[0]
                assembled.saveGState()
                assembled.scaleBy(x: k, y: k)
                assembled.translateBy(x: -p.frame.minX, y: -p.frame.minY)
                assembled.clip(to: p.clip)
                assembled.setFillColor(gray: 1, alpha: 1)
                assembled.fill(p.clip)
                SheetRenderer.draw(side, layout: l, document: doc, in: assembled)
                assembled.restoreGState()
            }
            whole.setFillColor(gray: 1, alpha: 1)
            whole.fill(CGRect(x: 0, y: 0, width: W, height: H))
            whole.scaleBy(x: first.scale * k, y: first.scale * k)
            doc.page(at: 0)!.draw(with: .cropBox, to: whole)
            let d = Self.difference(assembled.makeImage()!, whole.makeImage()!)
            print("AFFICHE", mode, orientation, tile.columns, tile.rows, d)
            XCTAssertLessThan(d, 0.003)
        }
    }

    func testSeveralFilesAndImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-fichiers")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let pdf = dir.appendingPathComponent("a.pdf"), locked = dir.appendingPathComponent("protege.pdf")
        let photo = dir.appendingPathComponent("photo.jpg"), bad = dir.appendingPathComponent("casse.pdf")
        try Self.samplePDF().write(to: pdf)
        XCTAssertTrue(PDFDocument(data: Self.samplePDF())!.write(to: locked, withOptions: [.ownerPasswordOption: "x"]))
        try Data("rien".utf8).write(to: bad)
        // Photo 600 × 300 couchée, à redresser d'un quart de tour (orientation 6) : moitié gauche rouge, droite bleue.
        let c = CGContext(data: nil, width: 600, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        c.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); c.fill(CGRect(x: 300, y: 0, width: 300, height: 300))
        let out = CGImageDestinationCreateWithURL(photo as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, c.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(out))

        let model = AppModel()
        model.open([pdf, photo, locked], adding: false)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.files.map(\.name), ["a.pdf", "photo.jpg", "protege.pdf"])
        XCTAssertEqual(model.pageCount, 11)
        XCTAssertEqual(model.shape.sizes[5], CGSize(width: 72, height: 144), "300 ppp, redressée")
        XCTAssertFalse(model.shape.spreads.contains(5))
        XCTAssertTrue(model.info!.summary.hasPrefix("3 fichiers · 11 pages"))

        // Photo redressée : le rouge (gauche) passe en haut.
        let image = try XCTUnwrap(SheetRenderer.image(model.layout!.sides[5], layout: model.layout!, document: model.document!, pixelsPerPoint: 0.5))
        let rep = NSBitmapImageRep(cgImage: image)
        let top = rep.colorAt(x: image.width / 2, y: image.height / 4)!, low = rep.colorAt(x: image.width / 2, y: image.height * 3 / 4)!
        XCTAssertGreaterThan(top.redComponent, 0.8); XCTAssertGreaterThan(low.blueComponent, 0.8)

        // Les pages réunies sont identiques à celles du fichier d'origine, même protégé.
        let original = PDFDocument(url: pdf)!
        for (offset, name) in [(0, "a"), (6, "protégé")] {
            for i in 0..<5 {
                let s = model.shape.sizes[offset + i], f = CGRect(origin: .zero, size: s)
                let plain = SheetLayout(paperSize: s, printable: f, landscape: false, columns: 1, rows: 1, sides: [],
                                        drawBorders: false, grayscale: false, duplex: .off)
                func draw(_ d: PDFDocument, _ n: Int) -> CGImage {
                    SheetRenderer.image(SheetSide(placements: [Placement(pageIndex: 0, source: SourcePage(pdfIndex: n, region: f),
                                                                         frame: f, clip: f, scale: 1, rotated: false)]),
                                        layout: plain, document: d, pixelsPerPoint: 1)!
                }
                XCTAssertLessThan(Self.difference(draw(model.document!, offset + i), draw(original, i)), 0.002, "\(name) \(i)")
            }
        }

        // Une page ignorée le reste quand l'ordre change ; un fichier retiré disparaît.
        model.toggleExcluded(5)
        model.moveFile(model.files[1].id, by: -1)
        XCTAssertEqual(model.files.map(\.name), ["photo.jpg", "a.pdf", "protege.pdf"])
        XCTAssertEqual(model.settings.excluded, [0])
        model.settings.excluded = []

        // Recto verso : chaque fichier commence sur un recto.
        model.settings.duplex = .book
        let firsts = model.layout!.sides.map { $0.placements.first?.pageIndex }
        XCTAssertEqual(firsts, [0, nil, 1, 2, 3, 4, 5, nil, 6, 7, 8, 9, 10])
        model.settings.separateFiles = false
        XCTAssertEqual(model.layout!.sides.count, 11)

        model.open([bad], adding: true)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.files.count, 3, "un fichier illisible ne touche pas aux autres")
        model.removeFile(model.files[0].id)
        XCTAssertEqual(model.pageCount, 10)
        model.removeFile(model.files[0].id); model.removeFile(model.files[0].id)
        XCTAssertNil(model.document); XCTAssertNil(model.layout); XCTAssertFalse(model.canPrint)
    }

    /// Une photo JPEG doit garder ses données compressées, pas gonfler en image brute.
    func testPhotoStaysCompressed() throws {
        let w = 2000, h = 1500
        var noise = [UInt8](repeating: 255, count: w * h * 4)
        var x: UInt32 = 1
        for i in noise.indices where i % 4 != 3 { x = x &* 1664525 &+ 1013904223; noise[i] = UInt8(x >> 24) }
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: CGDataProvider(data: Data(noise) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let jpeg = NSMutableData()
        let out = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        CGImageDestinationFinalize(out)
        let pdf = try XCTUnwrap(ImageConverter.pdf(from: jpeg as Data))
        print("PHOTO", jpeg.length, pdf.data.count)
        XCTAssertLessThan(Double(pdf.data.count), Double(jpeg.length) * 1.3)
    }

    /// Vrais clics de souris : la miniature affiche la page, sa case la retire de l'impression.
    func testClicks() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-clics.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open(source)
        let view = NSHostingView(rootView: ContentView().environmentObject(model))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 1180, height: 1000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        func wait(_ what: String, _ done: () -> Bool) async throws {
            let start = Date()
            while !done() && Date().timeIntervalSince(start) < 5 { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertTrue(done(), what)
        }
        func click(_ x: CGFloat, _ y: CGFloat) {
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: view.bounds.height - y), modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            window.sendEvent(event(.leftMouseDown))
            if let up = NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) {
                window.sendEvent(up)
            }
        }
        func scrollViews(_ v: NSView) -> [NSScrollView] {
            (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollViews)
        }
        func preview() -> NSScrollView? { scrollViews(view).max { $0.frame.width < $1.frame.width } }

        try await wait("aperçu affiché") { (preview()?.documentView?.frame.height ?? 0) > 2000 }
        let before = preview()!.documentVisibleRect.minY
        click(64, 615)      // miniature de la page 5
        try await wait("page 5 demandée") { model.shownPage?.page == 4 }
        try await wait("aperçu défilé") { abs(preview()!.documentVisibleRect.minY - before) > 2000 }
        XCTAssertTrue(model.settings.excluded.isEmpty, "un clic sur la page ne doit rien masquer")

        click(92, 76)       // case de la page 1
        try await wait("page 1 décochée") { model.settings.excluded == [0] }
        XCTAssertEqual(model.layout?.sides.count, 4)
        XCTAssertEqual(model.shownPage?.page, 4, "la case ne doit pas changer de page")
        click(92, 76)
        try await wait("page 1 recochée") { model.settings.excluded.isEmpty }
    }

    /// Vrai glisser à la souris : la page 1 déposée sous la page 2, puis défilement automatique au bord.
    func testDragPages() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-glisser.pdf")
        try Self.samplePDF().write(to: source)
        let model = AppModel()
        model.open([source, source, source], adding: false)
        XCTAssertEqual(model.pageCount, 15)
        let view = NSHostingView(rootView: ContentView().environmentObject(model))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 1180, height: 700),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: view.bounds.height - y), modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func drag(_ from: CGFloat, _ to: CGFloat, shot: String? = nil, until done: () -> Bool = { true }) async throws {
            send(.leftMouseDown, 50, from)
            for step in 1...10 {
                send(.leftMouseDragged, 50, from + (to - from) * CGFloat(step) / 10)
                try await Task.sleep(for: .milliseconds(20))
            }
            try await Task.sleep(for: .milliseconds(150))
            for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(50)) }
            if let shot, let rep = capture(view) {
                try rep.representation(using: .png, properties: [:])?
                    .write(to: FileManager.default.temporaryDirectory.appendingPathComponent(shot))
            }
            send(.leftMouseUp, 50, to)
            try await Task.sleep(for: .milliseconds(200))
        }
        _ = await settled(view)
        try await drag(130, 290, shot: "epreuve-ui-glisser.png")
        print("GLISSER", model.settings.order)
        XCTAssertEqual(Array(model.pageOrder.prefix(4)), [1, 0, 2, 3])
        XCTAssertNil(model.shownPage, "glisser ne doit pas compter comme un clic")
        XCTAssertEqual(model.layout?.sides.prefix(3).map(\.pageNames), ["page 2", "page 1", "page 3"])

        // Maintenue en bas de la colonne, la page descend jusqu'à la fin du document.
        model.settings.order = []
        _ = await settled(view)
        func scrollViews(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrollViews) }
        let strip = try XCTUnwrap(scrollViews(view).min { $0.frame.width < $1.frame.width })
        try await drag(130, 650) { strip.documentVisibleRect.maxY >= strip.documentView!.frame.height - 1 }
        print("GLISSER", model.settings.order)
        XCTAssertEqual(model.pageOrder.last, 0)
        XCTAssertEqual(model.pageOrder.count, 15)

        // Lâchée hors de la colonne : rien ne change.
        let before = model.pageOrder
        _ = await settled(view)
        send(.leftMouseDown, 50, 300); send(.leftMouseDragged, 200, 400); send(.leftMouseDragged, 500, 400)
        try await Task.sleep(for: .milliseconds(100))
        send(.leftMouseUp, 500, 400)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.pageOrder, before)
    }

    func testPageOrder() throws {
        let l = layout([a4, a4, a4, a4, a4]) { $0.order = [4, 0, 1, 2, 3]; $0.excluded = [1]; $0.duplex = .book }
        XCTAssertEqual(l.sides.map(\.pageNames), ["page 5", "page 1", "page 3", "page 4"])
        XCTAssertEqual(layout([a4, a4, a4, a4]) { $0.order = [3, 0, 1, 2]; $0.pagesPerSheet = 4 }.sides.map(\.pageNames), ["pages 4, 1, 2, 3"])
        XCTAssertEqual(layout([a4, a4, a4, a4]) { $0.pagesPerSheet = 4 }.sides.map(\.pageNames), ["pages 1 à 4"])
        XCTAssertEqual(layout([a4, a4, a4, a4]) { $0.order = [3, 2, 1, 0]; $0.rangeText = "1-3" }.sides.map(\.pageNames), ["page 3", "page 2", "page 1"])

        let dir = FileManager.default.temporaryDirectory
        let a = dir.appendingPathComponent("epreuve-ordre-a.pdf"), b = dir.appendingPathComponent("epreuve-ordre-b.pdf")
        try Self.samplePDF().write(to: a); try Self.samplePDF().write(to: b)
        let model = AppModel()
        model.open(a)
        model.movePage(4, to: 0)
        XCTAssertEqual(model.settings.order, [4, 0, 1, 2, 3])
        model.toggleExcluded(4)
        model.open([b], adding: true)            // l'ordre choisi reste, le nouveau fichier suit
        XCTAssertEqual(model.pageOrder, [4, 0, 1, 2, 3, 5, 6, 7, 8, 9])
        XCTAssertFalse(model.mixesFiles)
        model.moveFile(model.files[1].id, by: -1) // b puis a, a gardant son ordre
        XCTAssertEqual(model.files.map(\.name), ["epreuve-ordre-b.pdf", "epreuve-ordre-a.pdf"])
        XCTAssertEqual(model.pageOrder, [0, 1, 2, 3, 4, 9, 5, 6, 7, 8])
        XCTAssertEqual(model.settings.excluded, [9])
        model.settings.duplex = .book
        XCTAssertEqual(model.layout?.sides.map(\.pageNames), ["page 1", "page 2", "page 3", "page 4", "page 5", nil,
                                                              "page 6", "page 7", "page 8", "page 9"])
        model.movePage(5, to: 2)                  // une page de a parmi celles de b
        XCTAssertTrue(model.mixesFiles)
        XCTAssertFalse(model.layout!.sides.contains { $0.placements.isEmpty })
        model.movePage(5, to: 7)
        XCTAssertEqual(model.pageOrder, [0, 1, 2, 3, 4, 9, 5, 6, 7, 8])
        model.removeFile(model.files[0].id)
        XCTAssertEqual(model.pageOrder, [4, 0, 1, 2, 3])
        XCTAssertEqual(model.settings.excluded, [4])
        model.movePage(4, to: 5)
        XCTAssertTrue(model.settings.order.isEmpty, "revenu à l'ordre du document")
        model.movePage(0, to: 3)
        model.open(b)
        XCTAssertTrue(model.settings.order.isEmpty, "un nouveau document repart dans son ordre")
    }

    /// Essai facultatif avec un vrai document : TEST_RUNNER_EPREUVE_PDF=/chemin/fichier.pdf
    func testRealDocument() async throws {
        guard let path = ProcessInfo.processInfo.environment["EPREUVE_PDF"] else { throw XCTSkip("pas de document") }
        let model = AppModel()
        model.open(URL(fileURLWithPath: path))
        let info = try XCTUnwrap(model.info)
        print("INFOS", info.summary, info.file.map { "\($0.label)=\($0.value)" }, info.metadata.map { "\($0.label)=\($0.value)" })
        let sheet = NSHostingView(rootView: DocumentInfoView(info: info).background(Color(nsColor: .windowBackgroundColor)))
        sheet.frame = CGRect(origin: .zero, size: sheet.fittingSize)
        sheet.layoutSubtreeIfNeeded()
        let infoRep = try XCTUnwrap(sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds))
        sheet.cacheDisplay(in: sheet.bounds, to: infoRep)
        try infoRep.representation(using: .png, properties: [:])?
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-ui-infos.png"))
        model.settings.excluded = [0, 4]
        let layout = try XCTUnwrap(model.layout), doc = try XCTUnwrap(model.document)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-reel.pdf")
        try? FileManager.default.removeItem(at: out)
        XCTAssertTrue(model.save(to: out))
        let printed = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(printed.pageCount, layout.sides.count)
        print("REEL", layout.sides.count, layout.landscape)
        for i in 0..<printed.pageCount {
            let a = SheetRenderer.image(layout.sides[i], layout: layout, document: doc, pixelsPerPoint: 1)!
            var plain = layout
            plain.printable = CGRect(origin: .zero, size: layout.paperSize)
            let f = plain.printable
            let side = SheetSide(placements: [Placement(pageIndex: i, source: SourcePage(pdfIndex: i, region: f),
                                                        frame: f, clip: f, scale: 1, rotated: false)])
            let b = SheetRenderer.image(side, layout: plain, document: printed, pixelsPerPoint: 1)!
            let d = Self.difference(a, b)
            print("DIFFREEL", i + 1, d)
            XCTAssertLessThan(d, 0.01)
        }
        XCTAssertEqual(layout.sides.count, model.pageCount - 2)
        model.settings.duplex = .book
        let view = NSHostingView(rootView: ContentView().environmentObject(model))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 1180, height: 1000),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        model.show(19)   // doit faire défiler jusqu'à la feuille de la page 20
        // Attend que l'aperçu soit dessiné (zone centrale de la première feuille non blanche).
        let start = Date()
        var rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        var drawn = false
        while !drawn && Date().timeIntervalSince(start) < 20 {
            try await Task.sleep(for: .milliseconds(100))
            rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let k = CGFloat(rep.pixelsWide) / view.bounds.width
            let dark = stride(from: 190, to: 470, by: 7).filter {
                (rep.colorAt(x: Int(CGFloat($0) * k), y: Int(270 * k))?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.85
            }
            drawn = dark.count > 5
        }
        print("APERCU", drawn, Date().timeIntervalSince(start))
        XCTAssertTrue(drawn)
        try rep.representation(using: .png, properties: [:])?
            .write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-ui-reel.png"))
    }

    func testLostContentWarning() throws {
        let doc = try XCTUnwrap(PDFDocument(data: Self.samplePDF()))
        let actual = layout([a4]) { $0.scaleMode = .actual }
        XCTAssertTrue(SheetRenderer.losesContent(actual.sides[0], layout: actual, document: doc))
        let fitted = layout([a4])
        XCTAssertFalse(SheetRenderer.losesContent(fitted.sides[0], layout: fitted, document: doc))
    }

    /// Part des pixels nettement différents.
    static func difference(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 1 }
        func bytes(_ i: CGImage) -> [UInt8] { [UInt8](i.dataProvider!.data! as Data) }
        let x = bytes(a), y = bytes(b)
        return Double(zip(x, y).filter { abs(Int($0) - Int($1)) > 48 }.count) / Double(x.count)
    }

    /// Cinq pages piégeuses : A4 portrait, A4 paysage, /Rotate, zone de rognage décalée, double page pivotée et rognée.
    static func samplePDF() -> Data {
        let doc = PDFDocument()
        let sizes = [CGSize(width: 595, height: 842), CGSize(width: 842, height: 595),
                     CGSize(width: 842, height: 595), CGSize(width: 700, height: 950),
                     CGSize(width: 700, height: 950)]
        for (i, size) in sizes.enumerated() {
            let data = NSMutableData()
            var box = CGRect(origin: .zero, size: size)
            let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
            ctx.beginPDFPage(nil)
            ctx.setFillColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1)
            ctx.fill(CGRect(x: 0, y: size.height - 60, width: size.width * 0.6, height: 60))
            ctx.setFillColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1)
            ctx.fill(CGRect(x: 50, y: 50, width: 90, height: 200))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            ("Page \(i + 1)" as NSString).draw(at: CGPoint(x: 180, y: size.height / 2),
                                               withAttributes: [.font: NSFont.boldSystemFont(ofSize: 80)])
            NSGraphicsContext.current = nil
            ctx.endPDFPage(); ctx.closePDF()
            let page = PDFDocument(data: data as Data)!.page(at: 0)!
            if i == 2 { page.rotation = 90 }
            if i == 3 { page.setBounds(CGRect(x: 40, y: 30, width: 600, height: 860), for: .cropBox) }
            if i == 4 {
                page.setBounds(CGRect(x: 40, y: 30, width: 600, height: 860), for: .cropBox)
                page.rotation = 270
            }
            doc.insert(page, at: i)
        }
        let out = doc.dataRepresentation()!
        try? out.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("epreuve-source.pdf"))
        return out
    }
}
