import CoreGraphics
import Foundation

// Moteur de mise en page : purement géométrique, sans interface.
// Repère PDF : origine en bas à gauche, unités en points (1/72 pouce).

enum OrientationChoice: String, CaseIterable { case auto, portrait, landscape }
enum ScaleMode: String, CaseIterable { case fit, actual, custom }
enum DuplexMode: String, CaseIterable { case off, book, notepad }
enum PosterMode: String, CaseIterable { case off, actual, sheets }
enum PageSubset: String, CaseIterable { case all, odd, even }

struct PrintSettings: Equatable {
    var copies = 1
    var rangeText = ""
    var subset = PageSubset.all
    var orientation = OrientationChoice.auto
    var scaleMode = ScaleMode.fit
    var customPercent = 100.0
    var marginMM = 0.0
    var pagesPerSheet = 1
    var drawBorders = false
    var duplex = DuplexMode.off
    var grayscale = false
    var quality: String?          // choix du pilote ; nil = son réglage par défaut
    var splitSpreads = false
    var separateFiles = true      // chaque fichier commence sur une nouvelle feuille
    var poster = PosterMode.off
    var posterSheets = 2          // largeur de l'affiche, en feuilles
    var posterOverlapMM = 10.0    // bande de collage entre deux feuilles
    var excluded: Set<Int> = []   // pages ignorées (rang à partir de 0)
    var order: [Int] = []         // ordre d'impression choisi à la main ; vide = celui du document
}

/// Papier vu par l'imprimante, dans les deux orientations.
struct PaperSpec: Equatable {
    var portraitSize: CGSize
    var portraitPrintable: CGRect
    var landscapeSize: CGSize
    var landscapePrintable: CGRect

    static let a4 = PaperSpec(
        portraitSize: CGSize(width: 595, height: 842),
        portraitPrintable: CGRect(x: 9, y: 9, width: 577, height: 824),
        landscapeSize: CGSize(width: 842, height: 595),
        landscapePrintable: CGRect(x: 9, y: 9, width: 824, height: 577))
}

/// Une page à imprimer : une page entière du PDF, ou la moitié d'une double page.
struct SourcePage: Equatable {
    var pdfIndex: Int
    var region: CGRect     // partie utilisée, dans la page telle qu'elle s'affiche (origine en bas à gauche)

    static func pages(sizes: [CGSize], spreads: Set<Int>) -> [SourcePage] {
        return sizes.enumerated().flatMap { i, size -> [SourcePage] in
            let whole = CGRect(origin: .zero, size: size)
            guard spreads.contains(i) else { return [SourcePage(pdfIndex: i, region: whole)] }
            let (left, right) = whole.divided(atDistance: size.width / 2, from: .minXEdge)
            return [SourcePage(pdfIndex: i, region: left), SourcePage(pdfIndex: i, region: right)]
        }
    }

    /// Pages considérées comme doubles : deux fois plus larges qu'une page simple du document si on en trouve
    /// (couverture, par exemple), sinon toutes les pages plus larges que hautes.
    static func spreadIndexes(_ sizes: [CGSize]) -> Set<Int> {
        let certain = certainSpreads(sizes)
        if !certain.isEmpty { return certain }
        return Set(sizes.indices.filter { sizes[$0].width > sizes[$0].height * 1.05 })
    }

    static func certainSpreads(_ sizes: [CGSize]) -> Set<Int> {
        Set(sizes.indices.filter { i in
            let s = sizes[i]
            return s.width > s.height && sizes.contains {
                abs($0.width * 2 - s.width) < s.width * 0.03 && abs($0.height - s.height) < s.height * 0.03
            }
        })
    }
}

/// Forme du document imprimé : un ou plusieurs fichiers à la suite.
struct DocumentShape: Equatable {
    var sizes: [CGSize] = []
    var fileOf: [Int] = []             // fichier d'origine de chaque page
    var spreads: Set<Int> = []         // doubles pages, repérées fichier par fichier
    var hasCertainSpreads = false

    init(files: [(sizes: [CGSize], isImage: Bool)]) {
        for (n, file) in files.enumerated() {
            if !file.isImage {
                spreads.formUnion(SourcePage.spreadIndexes(file.sizes).map { $0 + sizes.count })
                hasCertainSpreads = hasCertainSpreads || !SourcePage.certainSpreads(file.sizes).isEmpty
            }
            sizes += file.sizes
            fileOf += Array(repeating: n, count: file.sizes.count)
        }
    }

    func pages(split: Bool) -> [SourcePage] { SourcePage.pages(sizes: sizes, spreads: split ? spreads : []) }
}

/// Morceau d'affiche porté par une feuille.
struct Tile: Equatable {
    var column: Int, row: Int, columns: Int, rows: Int
    var overlap: CGFloat
    var name: String { Self.name(column: column, row: row) }
    static func name(column: Int, row: Int) -> String {
        let letter = String(UnicodeScalar(UInt8(65 + column % 26)))
        return (column >= 26 ? String(UnicodeScalar(UInt8(64 + min(26, column / 26)))) : "") + letter + "\(row + 1)"
    }
}

struct Placement: Equatable {
    var pageIndex: Int     // rang parmi les pages à imprimer
    var source: SourcePage
    var frame: CGRect      // rectangle occupé par la page sur la feuille
    var clip: CGRect       // zone au-delà de laquelle rien n'est imprimé
    var scale: CGFloat
    var rotated: Bool      // pivotée d'un quart de tour
    var tile: Tile? = nil  // affiche : ce qui dépasse se trouve sur les autres feuilles
    var overflows: Bool { tile == nil && !clip.insetBy(dx: -0.5, dy: -0.5).contains(frame) }
}

/// Une face de feuille.
struct SheetSide: Equatable {
    var placements: [Placement]

    /// « page 3 », « pages 1 à 4 », ou « pages 1, 5, 2 » quand elles ne se suivent pas.
    var pageNames: String? {
        let n = placements.map { $0.pageIndex + 1 }
        guard let first = n.first, let last = n.last else { return nil }
        if n.count == 1 { return "page \(first)" }
        return "pages " + (n == Array(first..<(first + n.count)) ? L("\(first) à \(last)", "\(first) to \(last)") : n.map(String.init).joined(separator: ", "))
    }
}

struct SheetLayout: Equatable {
    var paperSize: CGSize
    var printable: CGRect
    var landscape: Bool
    var columns: Int
    var rows: Int
    var sides: [SheetSide]
    var drawBorders: Bool
    var grayscale: Bool
    var duplex: DuplexMode
    var posterMarks = true

    var sheetCount: Int { duplex == .off ? sides.count : (sides.count + 1) / 2 }

    /// Reliure sur le bord long du papier ? (livre en portrait, calepin en paysage)
    var bindsOnLongEdge: Bool { (duplex == .book) != landscape }
}

enum LayoutEngine {
    static let pointsPerMM: CGFloat = 72 / 25.4
    static let gap: CGFloat = 10

    /// `pageSizes` : dimensions affichées des pages du PDF.
    static func makeLayout(pageSizes: [CGSize], paper: PaperSpec, settings: PrintSettings) -> SheetLayout {
        makeLayout(shape: DocumentShape(files: [(pageSizes, false)]), paper: paper, settings: settings)
    }

    static func makeLayout(shape: DocumentShape, paper: PaperSpec, settings s: PrintSettings) -> SheetLayout {
        let sources = shape.pages(split: s.splitSpreads)
        let pageSizes = sources.map(\.region.size)
        let pages = selectedPages(settings: s, pageCount: pageSizes.count) ?? []
        let reference = referenceSize(pages.map { pageSizes[$0] })
        if s.poster != .off { return posterLayout(pages, sources, reference, paper, s) }

        let portrait = candidate(false, paper, s, reference)
        let landscape = candidate(true, paper, s, reference)
        let isLandscape: Bool
        switch s.orientation {
        case .portrait: isLandscape = false
        case .landscape: isLandscape = true
        case .auto: isLandscape = landscape.scale > portrait.scale * 1.001
        }
        let pick = isLandscape ? landscape : portrait
        let size = isLandscape ? paper.landscapeSize : paper.portraitSize
        let printable = isLandscape ? paper.landscapePrintable : paper.portraitPrintable
        let single = s.pagesPerSheet == 1

        var sides: [SheetSide] = []
        for (group, startsFile) in groups(pages, sources, shape, s) {
            // En recto verso, un nouveau fichier ne commence jamais au dos du précédent.
            if startsFile && s.duplex != .off && sides.count % 2 == 1 { sides.append(SheetSide(placements: [])) }
            sides.append(SheetSide(placements: group.enumerated().map { slot, page in
                let cell = cellRect(slot, columns: pick.columns, rows: pick.rows, in: pick.content)
                let source = pageSizes[page]
                // En automatique, une page dont le sens diffère du reste est pivotée pour remplir la feuille.
                let rotated = single && s.orientation == .auto
                    && isWide(source) != isWide(size) && !isSquare(source)
                let visual = rotated ? CGSize(width: source.height, height: source.width) : source
                let scale: CGFloat
                let center: CGPoint
                let clip: CGRect
                if single && s.scaleMode != .fit {
                    scale = s.scaleMode == .actual ? 1 : CGFloat(s.customPercent / 100)
                    center = CGPoint(x: size.width / 2, y: size.height / 2)
                    clip = printable
                } else {
                    scale = fitScale(visual, in: cell.size)
                    center = CGPoint(x: cell.midX, y: cell.midY)
                    clip = cell
                }
                let w = visual.width * scale, h = visual.height * scale
                return Placement(pageIndex: page, source: sources[page],
                                 frame: CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h),
                                 clip: clip, scale: scale, rotated: rotated)
            }))
        }
        return SheetLayout(paperSize: size, printable: printable, landscape: isLandscape,
                           columns: pick.columns, rows: pick.rows, sides: sides,
                           drawBorders: s.drawBorders && !single, grayscale: s.grayscale, duplex: s.duplex)
    }

    /// Pages choisies (index à partir de 0), ou nil si la saisie est invalide.
    static func selectedPages(settings s: PrintSettings, pageCount: Int) -> [Int]? {
        guard let range = parseRange(s.rangeText, pageCount: pageCount) else { return nil }
        var pages = range.filter { !s.excluded.contains($0) }
        if !s.order.isEmpty {
            // Une page garde son numéro d'origine, seule sa place change.
            let rank = Dictionary(s.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            pages.sort { rank[$0, default: $0] < rank[$1, default: $1] }
        }
        switch s.subset {
        case .all: return pages
        case .odd: return pages.filter { $0 % 2 == 0 }
        case .even: return pages.filter { $0 % 2 == 1 }
        }
    }

    /// « 1-3, 5, 8- » → [0, 1, 2, 4, 7…]. Vide = tout le document.
    static func parseRange(_ text: String, pageCount: Int) -> [Int]? {
        let cleaned = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "–", with: "-")
        if cleaned.isEmpty { return Array(0..<pageCount) }
        var result: [Int] = []
        for part in cleaned.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
            let low: Int, high: Int
            switch ends.count {
            case 1:
                guard let n = Int(ends[0]) else { return nil }
                (low, high) = (n, n)
            case 2:
                guard part.count > 1,
                      let a = ends[0].isEmpty ? 1 : Int(ends[0]),
                      let b = ends[1].isEmpty ? pageCount : Int(ends[1]) else { return nil }
                (low, high) = (a, b)
            default: return nil
            }
            guard low >= 1, high <= pageCount, low <= high else { return nil }
            result.append(contentsOf: (low - 1)..<high)
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Affiche

    /// Échelle et nombre de feuilles pour une page, chaque feuille recouvrant la précédente de `overlap`.
    static func posterGrid(_ page: CGSize, content: CGSize, overlap: CGFloat, _ s: PrintSettings) -> (scale: CGFloat, columns: Int, rows: Int) {
        func count(_ length: CGFloat, _ sheet: CGFloat) -> Int {
            max(1, Int(ceil((length - overlap) / (sheet - overlap) - 0.001)))
        }
        guard page.width > 0, page.height > 0 else { return (1, 1, 1) }
        if s.poster == .actual { return (1, count(page.width, content.width), count(page.height, content.height)) }
        let n = CGFloat(max(1, s.posterSheets))
        let scale = (n * content.width - (n - 1) * overlap) / page.width
        return (scale, Int(n), count(page.height * scale, content.height))
    }

    private static func posterLayout(_ pages: [Int], _ sources: [SourcePage], _ reference: CGSize,
                                     _ paper: PaperSpec, _ s: PrintSettings) -> SheetLayout {
        func grid(_ page: CGSize, _ content: CGRect) -> (scale: CGFloat, columns: Int, rows: Int, overlap: CGFloat) {
            let overlap = min(CGFloat(s.posterOverlapMM) * pointsPerMM, min(content.width, content.height) * 0.4)
            let g = posterGrid(page, content: content.size, overlap: overlap, s)
            return (g.scale, g.columns, g.rows, overlap)
        }
        /// Part du papier réellement couverte par l'affiche.
        func usage(_ landscape: Bool) -> CGFloat {
            let content = contentRect(landscape, paper, s), g = grid(reference, content)
            return reference.width * reference.height * g.scale * g.scale
                / (CGFloat(g.columns * g.rows) * content.width * content.height)
        }
        let isLandscape = switch s.orientation {
        case .portrait: false
        case .landscape: true
        case .auto: usage(true) > usage(false) * 1.001
        }
        let content = contentRect(isLandscape, paper, s)
        var sides: [SheetSide] = []
        for page in pages {
            let size = sources[page].region.size
            let g = grid(size, content)
            let w = size.width * g.scale, h = size.height * g.scale
            for row in 0..<g.rows {
                for column in 0..<g.columns {
                    let x = content.minX - CGFloat(column) * (content.width - g.overlap)
                    let top = content.maxY + CGFloat(row) * (content.height - g.overlap)
                    sides.append(SheetSide(placements: [Placement(
                        pageIndex: page, source: sources[page], frame: CGRect(x: x, y: top - h, width: w, height: h),
                        clip: content, scale: g.scale, rotated: false,
                        tile: Tile(column: column, row: row, columns: g.columns, rows: g.rows, overlap: g.overlap))]))
                }
            }
        }
        return SheetLayout(paperSize: isLandscape ? paper.landscapeSize : paper.portraitSize,
                           printable: isLandscape ? paper.landscapePrintable : paper.portraitPrintable,
                           landscape: isLandscape, columns: 1, rows: 1, sides: sides,
                           drawBorders: false, grayscale: s.grayscale, duplex: .off)
    }

    // MARK: - Détails

    /// Pages réunies sur une même face. `startsFile` : la face commence un autre fichier.
    private static func groups(_ pages: [Int], _ sources: [SourcePage], _ shape: DocumentShape,
                               _ s: PrintSettings) -> [(pages: [Int], startsFile: Bool)] {
        var result: [(pages: [Int], startsFile: Bool)] = []
        var lastFile: Int?
        let separate = s.separateFiles && !mixesFiles(pages.map { shape.fileOf[sources[$0].pdfIndex] })
        for page in pages {
            let file = shape.fileOf[sources[page].pdfIndex]
            let newFile = separate && lastFile != nil && file != lastFile
            if result.isEmpty || newFile || result[result.count - 1].pages.count == s.pagesPerSheet {
                result.append(([page], newFile))
            } else {
                result[result.count - 1].pages.append(page)
            }
            lastFile = file
        }
        return result
    }

    /// Des pages d'un fichier sont-elles glissées parmi celles d'un autre ? Il n'y a alors plus de début de fichier à respecter.
    static func mixesFiles(_ files: [Int]) -> Bool {
        var runs = 0, last: Int?
        for file in files where file != last { runs += 1; last = file }
        return runs > Set(files).count
    }

    private static func contentRect(_ landscape: Bool, _ paper: PaperSpec, _ s: PrintSettings) -> CGRect {
        let size = landscape ? paper.landscapeSize : paper.portraitSize
        let printable = landscape ? paper.landscapePrintable : paper.portraitPrintable
        let margin = CGFloat(s.marginMM) * pointsPerMM
        let content = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin).intersection(printable)
        return content.isNull || content.width < 36 || content.height < 36 ? printable : content
    }

    private struct Candidate { var columns: Int; var rows: Int; var content: CGRect; var scale: CGFloat }

    private static func candidate(_ landscape: Bool, _ paper: PaperSpec, _ s: PrintSettings, _ page: CGSize) -> Candidate {
        let content = contentRect(landscape, paper, s)
        let n = s.pagesPerSheet
        return (1...n).filter { n % $0 == 0 }.map { columns in
            let rows = n / columns
            let cell = cellRect(0, columns: columns, rows: rows, in: content).size
            return Candidate(columns: columns, rows: rows, content: content, scale: fitScale(page, in: cell))
        }.max { $0.scale < $1.scale }!
    }

    private static func cellRect(_ slot: Int, columns: Int, rows: Int, in r: CGRect) -> CGRect {
        let w = (r.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let h = (r.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        return CGRect(x: r.minX + CGFloat(slot % columns) * (w + gap),
                      y: r.maxY - h - CGFloat(slot / columns) * (h + gap), width: w, height: h)
    }

    private static func fitScale(_ page: CGSize, in box: CGSize) -> CGFloat {
        guard page.width > 0, page.height > 0 else { return 1 }
        return max(0.001, min(box.width / page.width, box.height / page.height))
    }

    private static func isWide(_ s: CGSize) -> Bool { s.width > s.height }
    private static func isSquare(_ s: CGSize) -> Bool { abs(s.width - s.height) < 1 }

    /// Taille représentative : celle de la première page du sens majoritaire.
    private static func referenceSize(_ sizes: [CGSize]) -> CGSize {
        let wide = sizes.filter(isWide)
        let majority = wide.count * 2 > sizes.count ? wide : sizes.filter { !isWide($0) }
        return majority.first ?? sizes.first ?? CGSize(width: 595, height: 842)
    }
}
