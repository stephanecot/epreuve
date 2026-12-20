import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Un fichier ouvert, PDF ou image. Une image devient un PDF d'une page à sa taille d'impression.
struct SourceFile: Identifiable {
    enum Failure: Error { case message(String), cancelled }

    let id = UUID()
    let url: URL
    let byteCount: Int
    let data: Data
    let password: String?
    let document: PDFDocument
    let sizes: [CGSize]
    let isImage: Bool
    let imageRows: [DocumentInfo.Row]
    var name: String { url.lastPathComponent }

    static func accepts(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .image)
    }

    init(url: URL, askPassword: (String) -> String?) throws {
        self.url = url
        let name = url.lastPathComponent
        guard let raw = try? Data(contentsOf: url) else { throw Failure.message(L("« \(name) » ne peut pas être lu.", "“\(name)” can't be read.")) }
        byteCount = raw.count
        isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
        if isImage {
            guard let converted = ImageConverter.pdf(from: raw) else {
                throw Failure.message(L("« \(name) » n'est pas une image lisible.", "“\(name)” is not a readable image."))
            }
            data = converted.data
            imageRows = converted.rows
        } else {
            data = raw
            imageRows = []
        }
        guard let doc = PDFDocument(data: data) else { throw Failure.message(L("« \(name) » n'est pas un PDF lisible.", "“\(name)” is not a readable PDF.")) }
        var typed: String?
        if doc.isLocked {
            typed = askPassword(name)
            guard let typed else { throw Failure.cancelled }
            guard doc.unlock(withPassword: typed) else { throw Failure.message(L("Mot de passe incorrect pour « \(name) ».", "Incorrect password for “\(name)”.")) }
        }
        password = typed
        guard doc.allowsPrinting else { throw Failure.message(L("L'auteur de « \(name) » a interdit son impression.", "The author of “\(name)” does not allow printing.")) }
        guard doc.pageCount > 0 else { throw Failure.message(L("« \(name) » ne contient aucune page.", "“\(name)” has no pages.")) }
        document = doc
        sizes = (0..<doc.pageCount).map { i in
            guard let page = doc.page(at: i) else { return .zero }
            let box = page.bounds(for: .cropBox)
            return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        }
    }

    /// Un seul PDF avec les pages de tous les fichiers, à la suite.
    static func merge(_ files: [SourceFile]) -> Data? {
        let merged = PDFDocument()
        for file in files {
            for i in 0..<file.document.pageCount {
                guard let page = file.document.page(at: i)?.copy() as? PDFPage else { return nil }
                merged.insert(page, at: merged.pageCount)
            }
        }
        return merged.dataRepresentation()
    }
}

enum ImageConverter {
    /// Résolution retenue quand l'image n'en donne pas de crédible (photos, captures d'écran).
    static let defaultDPI: CGFloat = 300

    static func pdf(from data: Data) -> (data: Data, rows: [DocumentInfo.Row])? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        // Un TIFF peut contenir plusieurs pages ; ailleurs, les images suivantes sont une animation ou des vignettes.
        let isTIFF = (CGImageSourceGetType(source) as String?) == UTType.tiff.identifier
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        var rows: [DocumentInfo.Row] = []
        var pages = 0
        for i in 0..<(isTIFF ? CGImageSourceGetCount(source) : 1) {
            guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { continue }
            let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any] ?? [:]
            let found = CGFloat((p[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0)
            let dpi = found > 96 ? found : defaultDPI
            let raw = CGSize(width: CGFloat(image.width) * 72 / dpi, height: CGFloat(image.height) * 72 / dpi)
            let orientation = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let size = orientation >= 5 ? CGSize(width: raw.height, height: raw.width) : raw
            var box = CGRect(origin: .zero, size: size)
            ctx.beginPage(mediaBox: &box)
            ctx.concatenate(transform(orientation, raw))
            ctx.draw(image, in: CGRect(origin: .zero, size: raw))
            ctx.endPage()
            pages += 1
            if i == 0 {
                let shown = orientation >= 5 ? (image.height, image.width) : (image.width, image.height)
                rows.append(.init(label: "Image", value: "\(shown.0) × \(shown.1) pixels"))
                let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
                let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
                if let camera = tiff?[kCGImagePropertyTIFFModel] as? String { rows.append(.init(label: L("Appareil", "Camera"), value: camera)) }
                if let date = exif?[kCGImagePropertyExifDateTimeOriginal] as? String { rows.append(.init(label: L("Prise le", "Taken"), value: date)) }
            }
        }
        ctx.closePDF()
        return pages > 0 ? (out as Data, rows) : nil
    }

    /// Redresse l'image selon l'orientation EXIF (1 à 8). `s` : taille avant redressement.
    private static func transform(_ orientation: Int, _ s: CGSize) -> CGAffineTransform {
        switch orientation {
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: s.width, ty: 0)
        case 3: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: s.width, ty: s.height)
        case 4: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: s.height)
        case 5: CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: s.height, ty: s.width)
        case 6: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: s.width)
        case 7: CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case 8: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: s.height, ty: 0)
        default: .identity
        }
    }
}
