import SwiftUI

/// Toutes les pages du document en miniature. Un clic affiche la page, la case choisit si elle s'imprime.
struct PageStrip: View {
    @EnvironmentObject var model: AppModel
    let renderer: PreviewRenderer

    var body: some View {
        let pages = model.sourcePages
        let selected = Set(model.layout?.sides.flatMap { $0.placements.map(\.pageIndex) } ?? [])
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Pages").font(.headline)
                if model.settings.excluded.isEmpty {
                    Text("Coché = imprimé").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Tout cocher") { model.settings.excluded = [] }
                        .buttonStyle(.link).font(.caption)
                }
            }
            .frame(height: 50)
            Divider()
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(pages.indices, id: \.self) { i in
                        if model.files.count > 1, let n = fileStarting(at: i, pages) { FileHeader(file: model.files[n], position: n) }
                        PageThumbnail(source: pages[i], number: i + 1, printed: selected.contains(i),
                                      renderer: renderer, documentID: model.documentID)
                    }
                }
                .padding(.vertical, 12)
            }
            Divider()
            Button("Ajouter", systemImage: "plus") { model.chooseFile(adding: true) }
                .buttonStyle(.borderless).frame(height: 38)
                .help("Ajouter des PDF ou des images à la suite (⇧⌘O)")
        }
        .frame(width: 128)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

extension PageStrip {
    /// Numéro du fichier qui commence à cette page, s'il y en a un.
    fileprivate func fileStarting(at i: Int, _ pages: [SourcePage]) -> Int? {
        let n = model.shape.fileOf[pages[i].pdfIndex]
        return i == 0 || model.shape.fileOf[pages[i - 1].pdfIndex] != n ? n : nil
    }
}

/// Nom du fichier au-dessus de ses pages, avec le menu pour le déplacer ou le retirer.
struct FileHeader: View {
    @EnvironmentObject var model: AppModel
    let file: SourceFile
    let position: Int

    var body: some View {
        Menu {
            Button("Monter", systemImage: "arrow.up") { model.moveFile(file.id, by: -1) }.disabled(position == 0)
            Button("Descendre", systemImage: "arrow.down") { model.moveFile(file.id, by: 1) }
                .disabled(position == model.files.count - 1)
            Divider()
            Button("Retirer", systemImage: "trash") { model.removeFile(file.id) }
        } label: {
            Text(file.name).font(.caption.bold()).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
        .padding(.horizontal, 8)
        .help(file.name + " : déplacer ou retirer")
    }
}

struct PageThumbnail: View {
    @EnvironmentObject var model: AppModel
    let source: SourcePage
    let number: Int
    let printed: Bool
    let renderer: PreviewRenderer
    let documentID: UUID
    @State private var image: CGImage?
    @State private var showsPage = false

    private struct Key: Equatable { var source: SourcePage, doc: UUID }

    var body: some View {
        let ratio = source.region.height / max(1, source.region.width)
        let width = min(84, 116 / ratio)
        let current = model.shownPage?.page == number - 1
        VStack(spacing: 4) {
            Button {
                model.show(number - 1)
                if !printed { showsPage = true }   // absente de l'aperçu : on la montre à part
            } label: {
                ZStack {
                    Color.white
                    if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
                }
                .frame(width: width, height: width * ratio)
                .opacity(printed ? 1 : 0.35)
                .overlay { Rectangle().strokeBorder(current ? Color.accentColor : .clear, lineWidth: 3).padding(-4) }
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Afficher la page \(number)")
            .accessibilityLabel("Afficher la page \(number)")
            .overlay(alignment: .topTrailing) { PrintCheckbox(page: number - 1).padding(3) }
            Text("\(number)").font(.caption).foregroundStyle(printed ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .popover(isPresented: $showsPage, arrowEdge: .trailing) {
            PagePeek(source: source, number: number, renderer: renderer)
        }
        .task(id: Key(source: source, doc: documentID)) {
            image = await renderer.thumbnail(source, maxPixels: 240)
        }
    }
}

/// Case « imprimer cette page », posée sur la page elle-même.
struct PrintCheckbox: View {
    @EnvironmentObject var model: AppModel
    let page: Int

    var body: some View {
        Toggle("Imprimer la page \(page + 1)", isOn: Binding(
            get: { !model.settings.excluded.contains(page) },
            set: { _ in model.toggleExcluded(page) }))
            .toggleStyle(.checkbox).labelsHidden()
            .padding(3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            .help("Décoche pour ne pas imprimer la page \(page + 1)")
    }
}

/// Vue agrandie d'une page qui ne sera pas imprimée.
struct PagePeek: View {
    let source: SourcePage
    let number: Int
    let renderer: PreviewRenderer
    @State private var image: CGImage?

    var body: some View {
        let k = 420 / max(1, source.region.width, source.region.height)
        VStack(spacing: 10) {
            ZStack {
                Color.white
                if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) } else { ProgressView() }
            }
            .frame(width: source.region.width * k, height: source.region.height * k)
            Text("Page \(number) · ne sera pas imprimée").foregroundStyle(.secondary)
        }
        .padding(14)
        .task { image = await renderer.thumbnail(source, maxPixels: 1000) }
    }
}
