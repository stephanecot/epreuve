import PDFKit
import SwiftUI

/// Ce que le fichier dit de lui-même : taille, dimensions des pages et métadonnées.
struct DocumentInfo: Equatable {
    struct Row: Equatable, Identifiable {
        var label: String, value: String
        var id: String { label }
    }
    var summary: String        // une ligne, sous le titre de la fenêtre
    var file: [Row]
    var metadata: [Row]
    var children: [DocumentInfo] = []

    init(files: [SourceFile]) {
        let each = files.map {
            DocumentInfo(document: $0.document, sizes: $0.sizes, byteCount: $0.byteCount, url: $0.url,
                         imageRows: $0.isImage ? $0.imageRows : nil)
        }
        if each.count == 1 { self = each[0]; return }
        let pages = files.reduce(0) { $0 + $1.sizes.count }
        let weight = Int64(files.reduce(0) { $0 + $1.byteCount }).formatted(.byteCount(style: .file).locale(Language.locale))
        summary = L("\(files.count) fichiers · \(pages) pages · \(weight)", "\(files.count) files · \(pages) pages · \(weight)")
        file = [Row(label: L("Fichiers", "Files"), value: "\(files.count)"), Row(label: "Pages", value: "\(pages)"),
                Row(label: L("Taille totale", "Total size"), value: weight)]
        metadata = []
        children = each
    }

    init(document: PDFDocument, sizes: [CGSize], byteCount: Int, url: URL, imageRows: [Row]? = nil) {
        let weight = Int64(byteCount).formatted(.byteCount(style: .file).locale(Language.locale))
        let groups = Self.pageSizes(sizes)
        let pages = "\(sizes.count) page\(sizes.count > 1 ? "s" : "")"
        summary = [pages, groups.count == 1 ? groups[0].name : L("\(groups.count) formats de page", "\(groups.count) page sizes"), weight].joined(separator: " · ")

        file = [
            Row(label: L("Fichier", "File"), value: url.lastPathComponent),
            Row(label: L("Dossier", "Folder"), value: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath),
            Row(label: L("Taille du fichier", "File size"), value: weight),
            Row(label: "Pages", value: "\(sizes.count)"),
            Row(label: groups.count > 1 ? L("Formats des pages", "Page sizes") : L("Format des pages", "Page size"), value: groups.count == 1 ? groups[0].name
                : groups.map { "\($0.name) (\($0.count) page\($0.count > 1 ? "s" : ""))" }.joined(separator: "\n")),
            Row(label: L("Version PDF", "PDF version"), value: "\(document.majorVersion).\(document.minorVersion)"),
            Row(label: L("Protégé", "Protected"), value: document.isEncrypted ? L("Oui", "Yes") : L("Non", "No")),
        ]

        if let imageRows {
            file.removeLast(2)   // version et protection du PDF : sans objet pour une image
            file += imageRows.prefix(1)
            metadata = Array(imageRows.dropFirst())
            return
        }

        let a = document.documentAttributes ?? [:]
        func text(_ key: PDFDocumentAttribute) -> String? {
            let value: String?
            switch a[key] {
            case let s as String: value = s
            case let list as [String]: value = list.joined(separator: ", ")
            case let d as Date: value = d.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Language.locale))
            default: value = nil
            }
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        metadata = [(L("Titre", "Title"), PDFDocumentAttribute.titleAttribute), (L("Auteur", "Author"), .authorAttribute), (L("Sujet", "Subject"), .subjectAttribute),
                    (L("Mots-clés", "Keywords"), .keywordsAttribute), (L("Créé avec", "Created with"), .creatorAttribute), (L("Converti par", "Converted by"), .producerAttribute),
                    (L("Créé le", "Created"), .creationDateAttribute), (L("Modifié le", "Modified"), .modificationDateAttribute)]
            .compactMap { label, key in text(key).map { Row(label: label, value: $0) } }
    }

    /// Formats différents, dans l'ordre d'apparition.
    static func pageSizes(_ sizes: [CGSize]) -> [(name: String, count: Int)] {
        var result: [(name: String, count: Int)] = []
        for size in sizes {
            let name = sizeName(size)
            if let i = result.firstIndex(where: { $0.name == name }) { result[i].count += 1 } else { result.append((name, 1)) }
        }
        return result
    }

    /// « A4 paysage (29,7 × 21 cm) » ou « 25 × 25 cm ».
    static func sizeName(_ size: CGSize) -> String {
        let mm = [size.width, size.height].map { $0 / LayoutEngine.pointsPerMM }
        let cm = mm.map { Double($0 / 10).formatted(.number.precision(.fractionLength(0...1)).locale(Language.locale)) }
            .joined(separator: " × ") + " cm"
        let known: [(String, CGFloat, CGFloat)] = [("A3", 297, 420), ("A4", 210, 297), ("A5", 148, 210), ("A6", 105, 148),
                                                   (L("Lettre US", "US Letter"), 215.9, 279.4)]
        guard let match = known.first(where: { abs($0.1 - mm.min()!) < 1.5 && abs($0.2 - mm.max()!) < 1.5 }) else { return cm }
        return "\(match.0) \(size.width > size.height ? L("paysage", "landscape") : "portrait") (\(cm))"
    }
}

struct DocumentInfoView: View {
    let info: DocumentInfo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section("Document", info.file)
                ForEach(info.children.indices, id: \.self) { i in
                    Divider()
                    section(info.children[i].file[0].value, Array(info.children[i].file.dropFirst()) + info.children[i].metadata)
                }
                if info.children.isEmpty {
                    Divider()
                    if info.metadata.isEmpty {
                        Text(L("Métadonnées", "Metadata")).font(.headline)
                        Text(L("Ce fichier n'en contient aucune.", "This file has none.")).foregroundStyle(.secondary)
                    } else {
                        section(L("Métadonnées", "Metadata"), info.metadata)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 400)
        .frame(maxHeight: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section(_ title: String, _ rows: [DocumentInfo.Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        Text(row.value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
