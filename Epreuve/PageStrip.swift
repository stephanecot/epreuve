import SwiftUI

/// Toutes les pages du document en miniature. Un clic affiche la page, la case choisit si elle s'imprime,
/// et on glisse une page pour changer sa place.
struct PageStrip: View {
    @EnvironmentObject var model: AppModel
    let renderer: PreviewRenderer

    private struct Drag: Equatable { var page: Int, location: CGPoint }
    /// Emplacement d'une miniature, valable pour un ordre de pages donné.
    private struct Slot: Equatable { var frame: CGRect, order: [Int], document: UUID }
    /// Hors de l'état SwiftUI : noter ces positions ne doit pas redessiner la colonne.
    private final class Slots { var byPage: [Int: Slot] = [:] }

    @State private var drag: Drag?
    @State private var slots = Slots()
    @State private var position = ScrollPosition(edge: .top)
    @State private var scroll = ScrollState()
    @GestureState private var dragging = false

    private struct ScrollState: Equatable { var offset: CGFloat = 0, height: CGFloat = 0, content: CGFloat = 0 }

    var body: some View {
        let pages = model.sourcePages
        let order = model.pageOrder
        let shownFiles = model.files.count > 1 ? model.filesAsShown : []
        let selected = Set(model.layout?.sides.flatMap { $0.placements.map(\.pageIndex) } ?? [])
        let target = drag.flatMap { insertion($0, order) }
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Pages").font(.headline)
                if model.settings.excluded.isEmpty && model.settings.order.isEmpty {
                    Text(L("Coché = imprimé", "Checked = printed")).font(.caption).foregroundStyle(.secondary)
                }
                if !model.settings.excluded.isEmpty {
                    Button(L("Tout cocher", "Check all")) { model.settings.excluded = [] }
                        .buttonStyle(.link).font(.caption)
                }
                if !model.settings.order.isEmpty {
                    Button(L("Ordre d'origine", "Original order")) { model.settings.order = [] }
                        .buttonStyle(.link).font(.caption)
                        .help(L("Remettre les pages dans l'ordre du document", "Put the pages back in document order"))
                }
            }
            .padding(.vertical, 6).frame(minHeight: 50)
            Divider()
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(order.enumerated()), id: \.element) { rank, i in
                        if shownFiles.count > 1, let file = fileStarting(at: rank, order, pages) {
                            FileHeader(file: file, position: shownFiles.firstIndex { $0.id == file.id } ?? 0)
                        }
                        PageThumbnail(source: pages[i], number: i + 1, rank: rank, printed: selected.contains(i),
                                      renderer: renderer, documentID: model.documentID)
                            .opacity(drag?.page == i ? 0.35 : 1)
                            .overlay(alignment: .top) { if target == rank { marker.offset(y: -7.5) } }
                            .overlay(alignment: .bottom) {
                                if target == order.count && rank == order.count - 1 { marker.offset(y: 7.5) }
                            }
                            .onGeometryChange(for: Slot.self) {
                                Slot(frame: $0.frame(in: .named("pages")), order: order, document: model.documentID)
                            } action: { slots.byPage[i] = $0 }
                    }
                }
                .padding(.vertical, 12)
                .coordinateSpace(.named("pages"))
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollState.self) {
                ScrollState(offset: $0.contentOffset.y, height: $0.containerSize.height, content: $0.contentSize.height)
            } action: { scroll = $1 }
            .coordinateSpace(.named("colonne"))
            .simultaneousGesture(dragGesture)
            .overlay(alignment: .topLeading) {
                if let drag {
                    DraggedPage(source: pages[drag.page], renderer: renderer)
                        .position(drag.location).allowsHitTesting(false)
                }
            }
            .clipped()
            .task(id: drag != nil) { await scrollNearEdges() }
            .onChange(of: dragging) { _, active in if !active { drag = nil } }   // geste interrompu
            Divider()
            Button(L("Ajouter", "Add"), systemImage: "plus") { model.chooseFile(adding: true) }
                .buttonStyle(.borderless).frame(height: 38)
                .help(L("Ajouter des PDF ou des images à la suite (⇧⌘O)", "Add PDFs or images to the end (⇧⌘O)"))
        }
        .frame(width: 128)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var marker: some View { Capsule().fill(Color.accentColor).frame(width: 104, height: 3) }

    /// Fichier dont une suite de pages commence à ce rang.
    private func fileStarting(at rank: Int, _ order: [Int], _ pages: [SourcePage]) -> SourceFile? {
        func file(_ r: Int) -> Int { model.shape.fileOf[pages[order[r]].pdfIndex] }
        return rank == 0 || file(rank - 1) != file(rank) ? model.files[file(rank)] : nil
    }

    // MARK: - Glisser une page

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("colonne"))
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                if drag != nil {
                    drag?.location = value.location
                } else if let page = page(at: value.startLocation) {
                    drag = Drag(page: page, location: value.location)
                }
            }
            .onEnded { value in
                defer { drag = nil }
                guard var done = drag else { return }
                done.location = value.location
                if let index = insertion(done, model.pageOrder) { model.movePage(done.page, to: index) }
            }
    }

    private func currentSlots(_ order: [Int]) -> [Int: CGRect] {
        slots.byPage.filter { $0.value.order == order && $0.value.document == model.documentID }.mapValues(\.frame)
    }

    private func page(at point: CGPoint) -> Int? {
        let inContent = CGPoint(x: point.x, y: point.y + scroll.offset)
        return currentSlots(model.pageOrder).first { $0.value.contains(inContent) }?.key
    }

    /// Rang où la page serait déposée, ou nil si elle ne bougerait pas ou si elle est hors de la colonne.
    private func insertion(_ drag: Drag, _ order: [Int]) -> Int? {
        guard (-20...148).contains(drag.location.x) else { return nil }
        let y = drag.location.y + scroll.offset
        let frames = currentSlots(order)
        let visible = order.indices.compactMap { rank in frames[order[rank]].map { (rank, $0) } }
            .filter { $0.1.maxY > scroll.offset - 200 && $0.1.minY < scroll.offset + scroll.height + 200 }
        guard let first = visible.first, let from = order.firstIndex(of: drag.page) else { return nil }
        let rank = visible.last { $0.1.midY < y }.map { $0.0 + 1 } ?? first.0
        return rank == from || rank == from + 1 ? nil : rank
    }

    /// Près du haut ou du bas de la colonne, les pages défilent toutes seules.
    private func scrollNearEdges() async {
        while drag != nil && !Task.isCancelled {
            if let y = drag?.location.y {
                let zone: CGFloat = 50
                let push = y < zone ? y - zone : y > scroll.height - zone ? y - scroll.height + zone : 0
                let limit = max(0, scroll.content - scroll.height)
                let next = min(limit, max(0, scroll.offset + max(-zone, min(zone, push)) * 0.4))
                if push != 0 && next != scroll.offset { position.scrollTo(y: next) }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}

/// La page qui suit la souris pendant le déplacement.
struct DraggedPage: View {
    let source: SourcePage
    let renderer: PreviewRenderer
    @State private var image: CGImage?

    var body: some View {
        let k = 76 / max(1, source.region.width, source.region.height)
        ZStack {
            Color.white
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
        }
        .frame(width: source.region.width * k, height: source.region.height * k)
        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 2))
        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
        .task { image = await renderer.thumbnail(source, maxPixels: 240) }
    }
}

/// Nom du fichier au-dessus de ses pages, avec le menu pour le déplacer ou le retirer.
struct FileHeader: View {
    @EnvironmentObject var model: AppModel
    let file: SourceFile
    let position: Int

    var body: some View {
        Menu {
            Button(L("Monter", "Move Up"), systemImage: "arrow.up") { model.moveFile(file.id, by: -1) }.disabled(position == 0)
            Button(L("Descendre", "Move Down"), systemImage: "arrow.down") { model.moveFile(file.id, by: 1) }
                .disabled(position >= model.files.count - 1)
            Divider()
            Button(L("Retirer", "Remove"), systemImage: "trash") { model.removeFile(file.id) }
        } label: {
            Text(file.name).font(.caption.bold()).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
        .padding(.horizontal, 8)
        .help(file.name + L(" : déplacer ou retirer", ": move or remove"))
    }
}

struct PageThumbnail: View {
    @EnvironmentObject var model: AppModel
    let source: SourcePage
    let number: Int      // numéro dans le document
    let rank: Int        // place dans l'impression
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
            .help(L("Clic : afficher la page \(number). Glisser : changer sa place.", "Click to show page \(number). Drag to move it."))
            .accessibilityLabel(L("Afficher la page \(number)", "Show page \(number)"))
            .overlay(alignment: .topTrailing) { PrintCheckbox(page: number - 1).padding(3) }
            Text("\(number)").font(.caption).foregroundStyle(printed ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            let last = model.pageCount - 1
            Button(L("Monter", "Move Up"), systemImage: "arrow.up") { model.movePage(number - 1, to: rank - 1) }.disabled(rank == 0)
            Button(L("Descendre", "Move Down"), systemImage: "arrow.down") { model.movePage(number - 1, to: rank + 2) }.disabled(rank == last)
            Divider()
            Button(L("Mettre au début", "Move to Start"), systemImage: "arrow.up.to.line") { model.movePage(number - 1, to: 0) }.disabled(rank == 0)
            Button(L("Mettre à la fin", "Move to End"), systemImage: "arrow.down.to.line") { model.movePage(number - 1, to: last + 1) }.disabled(rank == last)
        }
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
        Toggle(L("Imprimer la page \(page + 1)", "Print page \(page + 1)"), isOn: Binding(
            get: { !model.settings.excluded.contains(page) },
            set: { _ in model.toggleExcluded(page) }))
            .toggleStyle(.checkbox).labelsHidden()
            .padding(3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            .help(L("Décoche pour ne pas imprimer la page \(page + 1)", "Uncheck to skip page \(page + 1)"))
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
            Text(L("Page \(number) · ne sera pas imprimée", "Page \(number) · will not be printed")).foregroundStyle(.secondary)
        }
        .padding(14)
        .task { image = await renderer.thumbnail(source, maxPixels: 1000) }
    }
}
