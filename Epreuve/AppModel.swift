import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var settings = PrintSettings() { didSet {
        guard settings != oldValue, !loading else { return }
        // La numérotation change : une sélection de pages faite avant n'a plus de sens.
        if settings.splitSpreads != oldValue.splitSpreads, !settings.rangeText.isEmpty || !settings.excluded.isEmpty {
            settings.rangeText = ""
            settings.excluded = []
        }
        if settings.splitSpreads != oldValue.splitSpreads {
            shownPage = nil
            settings.order = []
        }
        relayout()
    } }
    @Published private(set) var printers: [PrinterChoice] = []
    @Published var printerID: String? { didSet { if printerID != oldValue { printerChanged() } } }
    @Published var paperID: String? { didSet { if paperID != oldValue { paperChanged() } } }
    @Published private(set) var document: PDFDocument?
    @Published private(set) var title = ""
    @Published private(set) var info: DocumentInfo?
    @Published var showsInfo = false
    @Published private(set) var layout: SheetLayout?
    @Published private(set) var renderer: PreviewRenderer?
    /// File de rendu à part : les miniatures ne doivent jamais retarder l'aperçu.
    @Published private(set) var thumbnailRenderer: PreviewRenderer?
    @Published private(set) var documentID = UUID()
    @Published private(set) var rangeIsValid = true
    @Published var errorMessage: String?
    /// Recto verso manuel en cours (rectos imprimés, versos à faire).
    @Published var manual: ManualDuplex?
    @Published var calibration: Calibration?
    private var sessionPaths: [String: PaperPath] = [:]
    /// Simulation : même chaîne d'impression, mais le résultat est un PDF au lieu de papier. Activée au départ.
    @Published var simulate = UserDefaults.standard.object(forKey: "simulate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(simulate, forKey: "simulate") }
    }

    /// Dernière page demandée d'un clic ; le compteur permet de redemander la même.
    struct ShownPage: Equatable { var page: Int, request: Int }
    @Published private(set) var shownPage: ShownPage?

    @Published private(set) var files: [SourceFile] = []
    private(set) var shape = DocumentShape(files: [])
    private var loading = false        // réglages modifiés par l'ouverture d'un fichier, pas par l'utilisateur
    private var lastOpened = Date.distantPast
    private var spec = PaperSpec.a4

    var printer: PrinterChoice? { printers.first { $0.id == printerID } }
    var paper: PaperChoice? { printer?.papers.first { $0.id == paperID } }
    /// Pages à imprimer, doubles pages séparées comprises.
    var sourcePages: [SourcePage] { shape.pages(split: settings.splitSpreads) }
    var pageCount: Int { sourcePages.count }
    var hasSpreads: Bool { !shape.spreads.isEmpty }
    var manualDuplex: Bool { (layout?.duplex ?? .off) != .off && printer?.driver.supportsDuplex != true }
    /// Une imprimante sans couleur imprime en gris : l'aperçu doit le montrer.
    var supportsColor: Bool { printer?.driver.supportsColor ?? true }
    var canPrint: Bool { (printer != nil || simulate) && rangeIsValid && !(layout?.sides.isEmpty ?? true) }

    init() {
        refreshPrinters()
        if printer == nil { paperChanged() }   // aucune imprimante : papier par défaut du Mac
    }

    /// Pour les tests : un Mac avec ces imprimantes seulement.
    init(printers list: [PrinterChoice]) {
        printers = list
        printerID = list.first?.id
        printerChanged()
    }

    func refreshPrinters() {
        printers = PrinterService.printers()
        if printer == nil { printerID = (printers.first(where: \.isDefault) ?? printers.first)?.id }
    }

    private func printerChanged() {
        // Les choix de qualité sont propres à chaque pilote.
        if let q = settings.quality, printer?.driver.quality?.choices.contains(where: { $0.id == q }) != true { settings.quality = nil }
        if paper == nil { paperID = printer?.defaultPaperID }
        paperChanged()
    }

    private func paperChanged() {
        spec = PrinterService.spec(printer: printer, paper: paper)
        relayout()
    }

    private func relayout() {
        guard document != nil else { layout = nil; return }
        rangeIsValid = LayoutEngine.selectedPages(settings: settings, pageCount: pageCount) != nil
        // Saisie en cours invalide : on garde le dernier aperçu valable.
        if rangeIsValid {
            var s = settings
            s.grayscale = s.grayscale || !supportsColor
            layout = LayoutEngine.makeLayout(shape: shape, paper: spec, settings: s)
        }
    }

    func show(_ page: Int) { shownPage = ShownPage(page: page, request: (shownPage?.request ?? 0) + 1) }

    // MARK: - Ordre des pages

    /// Pages dans l'ordre d'impression, ignorées comprises. Chacune garde son numéro d'origine.
    var pageOrder: [Int] { settings.order.isEmpty ? Array(0..<pageCount) : settings.order }

    /// Place `page` avant celle qui occupe actuellement le rang `index` (ou à la fin).
    func movePage(_ page: Int, to index: Int) {
        var order = pageOrder
        guard let from = order.firstIndex(of: page), (0...order.count).contains(index) else { return }
        order.remove(at: from)
        order.insert(page, at: index > from ? index - 1 : index)
        settings.order = order == Array(0..<pageCount) ? [] : order
    }

    private var fileOfEachPage: [Int] { let pages = sourcePages; return pageOrder.map { shape.fileOf[pages[$0].pdfIndex] } }
    var mixesFiles: Bool { LayoutEngine.mixesFiles(fileOfEachPage) }

    /// Fichiers tels qu'ils se présentent dans la colonne des pages.
    var filesAsShown: [SourceFile] {
        var seen = Set<Int>()
        return fileOfEachPage.filter { seen.insert($0).inserted }.map { files[$0] }
    }

    func toggleExcluded(_ page: Int) { settings.excluded.formSymmetricDifference([page]) }

    /// Ignore toutes les pages portées par ces faces.
    func exclude(_ sides: some Sequence<SheetSide>) {
        settings.excluded.formUnion(sides.flatMap { $0.placements.map(\.pageIndex) })
    }

    // MARK: - Ouverture

    func chooseFile(adding: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf, .image]
        panel.allowsMultipleSelection = true
        panel.prompt = adding ? L("Ajouter", "Add") : L("Ouvrir", "Open")
        if panel.runModal() == .OK { open(panel.urls, adding: adding) }
    }

    func open(_ url: URL) { open([url], adding: false) }

    /// Depuis le Finder, plusieurs fichiers ouverts ensemble arrivent un par un.
    func openFromFinder(_ url: URL) {
        open([url], adding: Date().timeIntervalSince(lastOpened) < 1.5)
        lastOpened = Date()
    }

    func open(_ urls: [URL], adding: Bool) {
        var opened: [SourceFile] = [], failures: [String] = []
        for url in urls {
            do {
                opened.append(try SourceFile(url: url, askPassword: askPassword))
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            } catch SourceFile.Failure.message(let text) {
                failures.append(text)
            } catch {}
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
        guard !opened.isEmpty else { return }
        use(adding ? files + opened : opened, reset: !adding)
    }

    func removeFile(_ id: SourceFile.ID) { use(files.filter { $0.id != id }, reset: false) }

    func moveFile(_ id: SourceFile.ID, by offset: Int) {
        var list = filesAsShown
        guard let i = list.firstIndex(where: { $0.id == id }), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset)
        use(list, reset: false, regroup: true)
    }

    /// Page désignée par son fichier : reste valable quand l'ordre des fichiers change.
    private struct PageKey: Hashable { var file: SourceFile.ID, page: Int, half: Int }

    private func pageKeys() -> [PageKey] {
        let starts = files.indices.map { n in files[..<n].reduce(0) { $0 + $1.sizes.count } }
        return sourcePages.map { p in
            let n = shape.fileOf[p.pdfIndex]
            return PageKey(file: files[n].id, page: p.pdfIndex - starts[n], half: p.region.minX > 0 ? 1 : 0)
        }
    }

    /// `regroup` : chaque fichier reprend toutes ses pages, dans l'ordre choisi.
    private func use(_ list: [SourceFile], reset: Bool, regroup: Bool = false) {
        guard !list.isEmpty else { close(); return }
        let single = list.count == 1 ? list[0] : nil
        guard let data = single?.data ?? SourceFile.merge(list),
              let doc = single?.document ?? PDFDocument(data: data),
              let main = PreviewRenderer(data: data, password: single?.password) else {
            errorMessage = L("Ces fichiers n'ont pas pu être réunis.", "These files could not be combined.")
            return
        }
        let keys = pageKeys()
        let ignored = Set(settings.excluded.filter(keys.indices.contains).map { keys[$0] })
        let oldOrder = settings.order.filter(keys.indices.contains).map { keys[$0] }
        let sameStart = list.starts(with: files) { $0.id == $1.id }
        let hadSpreads = hasSpreads

        loading = true
        files = list
        shape = DocumentShape(files: list.map { ($0.sizes, $0.isImage) })
        var s = settings
        if reset {
            s.subset = .all
            s.splitSpreads = shape.hasCertainSpreads   // livret détecté : séparé d'office
        } else if !hadSpreads {
            s.splitSpreads = shape.hasCertainSpreads
        }
        if reset || !sameStart { s.rangeText = "" }
        settings = s
        let newKeys = pageKeys()
        s.excluded = reset ? [] : Set(newKeys.enumerated().filter { ignored.contains($0.element) }.map(\.offset))
        if reset || oldOrder.isEmpty {
            s.order = []
        } else {
            let place = Dictionary(uniqueKeysWithValues: newKeys.enumerated().map { ($1, $0) })
            var order = oldOrder.compactMap { place[$0] }
            let kept = Set(order)
            order += newKeys.indices.filter { !kept.contains($0) }   // fichiers ajoutés : à la fin
            if regroup {
                order = list.flatMap { file in order.filter { newKeys[$0].file == file.id } }
            }
            s.order = order == Array(newKeys.indices) ? [] : order
        }
        settings = s
        loading = false

        info = DocumentInfo(files: list)
        title = list[0].name + (list.count > 1 ? L(" et \(list.count - 1) autre\(list.count > 2 ? "s" : "")", " and \(list.count - 1) more") : "")
        document = doc
        renderer = main
        thumbnailRenderer = PreviewRenderer(data: data, password: single?.password)
        documentID = UUID()
        shownPage = nil
        relayout()
    }

    private func close() {
        files = []
        shape = DocumentShape(files: [])
        document = nil; renderer = nil; thumbnailRenderer = nil; info = nil; shownPage = nil
        title = ""
        settings.rangeText = ""
        settings.excluded = []
        settings.order = []
        relayout()
    }

    private func askPassword(_ name: String) -> String? {
        let alert = NSAlert()
        alert.messageText = L("« \(name) » est protégé", "“\(name)” is password protected")
        alert.informativeText = L("Saisis son mot de passe pour l'ouvrir.", "Enter its password to open it.")
        let field = NSSecureTextField(frame: CGRect(x: 0, y: 0, width: 240, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: L("Ouvrir", "Open"))
        alert.addButton(withTitle: L("Annuler", "Cancel"))
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }

    // MARK: - Impression

    func print() {
        guard canPrint, let layout else { return }
        if simulate { send(nil); return }
        if manualDuplex && layout.sides.count > 1 {
            if paperPath == nil { calibration = Calibration(next: .print); return }
            if send(PrintJob.fronts(layout, copies: settings.copies)) { startBacks() }
        } else {
            send(nil)
        }
    }

    var canPrintBacks: Bool { canPrint && manualDuplex && (layout?.sides.count ?? 0) > 1 }

    /// Ouvre le guide des versos, aussi quand les rectos ont déjà été imprimés plus tôt.
    func startBacks() {
        guard canPrintBacks, let layout, let printer else { return }
        guard let path = paperPath else { calibration = Calibration(next: .backs); return }
        manual = ManualDuplex(layout: layout, copies: settings.copies, driverReverses: printer.driver.reversesOutput, path: path,
                              landscapeLeftLeads: PrinterService.landscapeLeftLeads(printer: printer, paper: paper))
    }

    // MARK: - Trajet du papier

    /// Réglage enregistré pour cette imprimante, sinon celui d'un modèle connu.
    var paperPath: PaperPath? {
        guard let printer else { return nil }
        if let data = UserDefaults.standard.data(forKey: "path-" + printer.id),
           let saved = try? JSONDecoder().decode(PaperPath.self, from: data) { return saved }
        return sessionPaths[printer.id] ?? PaperPath.known(model: printer.driver.model)
    }

    private func savePath(_ path: PaperPath) {
        guard let printer, let data = try? JSONEncoder().encode(path) else { return }
        UserDefaults.standard.set(data, forKey: "path-" + printer.id)
        UserDefaults.standard.removeObject(forKey: "confirmed-" + printer.id)   // trajet changé : à revérifier
    }

    var canCalibrate: Bool { printer != nil && printer?.driver.supportsDuplex != true && !simulate }
    func startCalibration() {
        manual = nil
        afterSheetUpdate { self.calibration = Calibration(next: .nothing, path: self.paperPath ?? PaperPath()) }
    }

    func printCalibrationPage() {
        guard let page = Calibration.page(size: spec.portraitSize) else { return }
        var s = PrintSettings()
        s.orientation = .portrait
        let sheet = LayoutEngine.makeLayout(pageSizes: [spec.portraitSize], paper: spec, settings: s)
        let ok = PrintJob.operation(layout: sheet, document: page, printer: printer, paper: paper, copies: 1,
                                    title: L("Page de réglage", "Setup page")).run()
        if ok { calibration?.printed = true } else { errorMessage = L("La page de réglage n'a pas pu être imprimée.", "The setup page could not be printed.") }
    }

    func finishCalibration(saving: Bool) {
        guard let done = calibration, let printer else { return }
        if saving { savePath(done.path) } else { sessionPaths[printer.id] = done.path }
        calibration = nil
        afterSheetUpdate {
            switch done.next {
            case .nothing: break
            case .print: self.print()
            case .backs: self.startBacks()
            }
        }
    }

    func printTrial() {
        guard let m = manual else { return }
        afterSheetUpdate { if self.send(m.job(m.nextTrial)) { self.manual?.trialSent() } }
    }

    /// Un essai sur papier a-t-il déjà réussi avec cette imprimante ?
    var trialSucceeded: Bool { simulate || printer.map { UserDefaults.standard.bool(forKey: "confirmed-" + $0.id) } ?? false }

    func confirmTrial() {
        guard !simulate, let printer, let m = manual else { return }
        savePath(m.path)
        UserDefaults.standard.set(true, forKey: "confirmed-" + printer.id)
    }

    func printRemainingBacks() {
        guard let m = manual else { return }
        manual = nil
        afterSheetUpdate { if !self.send(m.job(m.pending)) { self.manual = m } }
    }

    /// Corrige la consigne et la retient pour cette imprimante.
    func correctManual(_ problem: ManualDuplex.Problem) {
        guard var m = manual else { return }
        m.correct(problem)
        savePath(m.path)
        manual = m
    }

    private func afterSheetUpdate(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { work() }
    }

    /// Envoie à l'imprimante, ou vers un PDF en simulation.
    @discardableResult
    private func send(_ sides: [SheetSide]?) -> Bool {
        guard let document, let layout = manual?.layout ?? layout else { return false }
        if simulate {
            guard let url = simulationURL(), save(to: url, sides: sides) else { return false }
            NSWorkspace.shared.open(url)
            return true
        }
        let ok = PrintJob.operation(layout: layout, document: document, printer: printer, paper: paper,
                                    copies: sides == nil ? settings.copies : 1, quality: settings.quality,
                                    sides: sides, title: title).run()
        if !ok { errorMessage = L("L'impression a été annulée ou n'a pas pu démarrer.", "Printing was canceled or could not start.") }
        return ok
    }

    private func simulationURL() -> URL? {
        let name = (title as NSString).deletingPathExtension + " - simulation.pdf"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    @discardableResult
    func save(to url: URL, sides: [SheetSide]? = nil) -> Bool {
        guard let layout, let document else { return false }
        let ok = PrintJob.operation(layout: layout, document: document, printer: printer, paper: paper, copies: 1,
                                    sides: sides, title: title, saveTo: url).run()
        if !ok { errorMessage = L("Le PDF n'a pas pu être enregistré.", "The PDF could not be saved.") }
        return ok
    }

    func exportPDF() {
        guard canPrint else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (title as NSString).deletingPathExtension + L(" - mis en page.pdf", " - laid out.pdf")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(to: url)
    }
}
