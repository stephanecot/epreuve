import SwiftUI

/// Les feuilles telles qu'elles sortiront, recto et verso côte à côte.
struct PreviewPane: View {
    let layout: SheetLayout
    let renderer: PreviewRenderer
    let documentID: UUID
    @EnvironmentObject private var model: AppModel
    @State private var zoom = 1.0

    private struct ResetKey: Hashable { var document: UUID, paper: CGSize, perRow: Int }

    private var perRow: Int { layout.duplex == .off ? 1 : 2 }

    var body: some View {
        GeometryReader { geo in
            let k = baseScale(geo.size) * zoom
            // Hauteur connue d'avance : le défilement reste exact même avec un long document.
            let height = CGFloat(layout.sheetCount) * (layout.paperSize.height * k + 26 + 30) - 30 + 56 + 36
            ScrollViewReader { scroller in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 30) {
                    ForEach(0..<layout.sheetCount, id: \.self) { sheet in
                        Group {
                            HStack(alignment: .top, spacing: 18) {
                                ForEach(0..<perRow, id: \.self) { face in
                                    let i = sheet * perRow + face
                                    SideView(side: i < layout.sides.count ? layout.sides[i] : nil,
                                             layout: layout, renderer: renderer, documentID: documentID, scale: k,
                                             caption: caption(sheet, face), ignore: { ignoreControl(i) })
                                }
                            }
                        }
                        .frame(height: layout.paperSize.height * k + 26)
                        .id(sheet)
                    }
                }
                .padding(28)
                .padding(.bottom, 36)   // place pour la barre de zoom
                .frame(height: height, alignment: .top)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .id(ResetKey(document: documentID, paper: layout.paperSize, perRow: perRow))   // repart de la feuille 1
            .onChange(of: model.shownPage) { _, shown in
                guard let shown, let side = layout.sides.firstIndex(where: { side in
                    side.placements.contains { $0.pageIndex == shown.page }
                }) else { return }
                scroller.scrollTo(side / perRow, anchor: .top)
            }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .overlay(alignment: .bottomTrailing) { zoomBar.padding(14) }
    }

    private func caption(_ sheet: Int, _ face: Int) -> String {
        let base = L("Feuille \(sheet + 1) sur \(layout.sheetCount)", "Sheet \(sheet + 1) of \(layout.sheetCount)")
        let named = perRow == 1 ? base : base + (face == 0 ? L(" · recto", " · front") : L(" · verso", " · back"))
        let i = sheet * perRow + face
        guard i < layout.sides.count, let pages = layout.sides[i].pageNames else { return named }
        if let tile = layout.sides[i].placements.first?.tile { return named + L(" · \(pages), morceau \(tile.name)", " · \(pages), piece \(tile.name)") }
        return named + " · " + pages
    }

    /// À 100 %, une feuille entière (ou la paire recto/verso) tient dans la fenêtre.
    private func baseScale(_ size: CGSize) -> CGFloat {
        let w = (size.width - 80 - 18 * CGFloat(perRow - 1)) / (layout.paperSize.width * CGFloat(perRow))
        let h = (size.height - 90) / layout.paperSize.height
        return max(0.1, min(w, h))
    }

    /// En recto verso, retire les deux faces d'un coup.
    @ViewBuilder private func ignoreControl(_ i: Int) -> some View {
        if perRow == 2 && i % 2 == 0 {
            Button(L("Ignorer la feuille", "Skip sheet"), systemImage: "eye.slash") {
                model.exclude(layout.sides[i..<min(i + 2, layout.sides.count)])
            }
            .buttonStyle(.borderless).help(L("Ne pas imprimer cette feuille, recto et verso", "Don't print this sheet, front or back"))
        }
    }

    private var zoomBar: some View {
        HStack(spacing: 8) {
            Button { zoom = max(0.5, zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-").help(L("Réduire", "Zoom out"))
            Button(L("Ajuster", "Fit")) { zoom = 1 }.keyboardShortcut("0").help(L("Voir la feuille entière", "Show the whole sheet"))
            Button { zoom = min(4, zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("+").help(L("Agrandir", "Zoom in"))
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
    }
}

struct SideView<Ignore: View>: View {
    let side: SheetSide?
    let layout: SheetLayout
    let renderer: PreviewRenderer
    let documentID: UUID
    let scale: CGFloat
    let caption: String
    @ViewBuilder let ignore: () -> Ignore
    @State private var rendered: RenderedSide?
    @State private var hovering = false
    @Environment(\.displayScale) private var displayScale

    private struct Key: Equatable {
        var side: SheetSide?, size: CGSize, printable: CGRect, gray: Bool, borders: Bool, scale: CGFloat, doc: UUID
    }

    var body: some View {
        let size = CGSize(width: layout.paperSize.width * scale, height: layout.paperSize.height * scale)
        VStack(spacing: 8) {
            ZStack {
                Color.white
                if side == nil {
                    Text(L("Verso vide", "Empty back side")).foregroundStyle(Color.gray)
                } else if let rendered {
                    Image(decorative: rendered.image, scale: 1).resizable().interpolation(.high)
                } else {
                    ProgressView()
                }
                printableOutline
            }
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                // Cases visibles au survol seulement, pour ne pas masquer ce qui sera imprimé.
                ForEach(side?.placements ?? [], id: \.pageIndex) { p in
                    PrintCheckbox(page: p.pageIndex)
                        .offset(x: max(0, p.frame.minX) * scale + 8,
                                y: max(0, layout.paperSize.height - p.frame.maxY) * scale + 8)
                }
                .opacity(hovering ? 1 : 0)
            }
            .onHover { hovering = $0 }
            .shadow(color: .black.opacity(0.28), radius: 7, y: 3)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(caption)

            HStack(spacing: 10) {
                Text(caption).foregroundStyle(.secondary)
                if side != nil { ignore() }
                if side != nil, rendered?.losesContent == true {
                    Label(L("Contenu coupé", "Content cut off"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help(L("Une partie de la page dépasse la zone que l'imprimante peut couvrir. Choisis « Ajuster » pour tout imprimer.", "Part of the page is outside the area the printer can reach. Choose “Fit” to print everything."))
                }
            }
            .font(.callout).lineLimit(1).frame(height: 18)
        }
        .task(id: Key(side: side, size: layout.paperSize, printable: layout.printable, gray: layout.grayscale,
                      borders: layout.drawBorders, scale: scale, doc: documentID)) {
            guard let side else { rendered = nil; return }
            if rendered != nil { try? await Task.sleep(for: .milliseconds(60)) }   // regroupe les réglages rapides
            if Task.isCancelled { return }
            let result = await renderer.render(side, layout: layout, pixelsPerPoint: min(6, scale * displayScale))
            if !Task.isCancelled, let result { rendered = result }
        }
    }

    /// Repère à l'écran seulement : la limite que l'imprimante ne peut pas dépasser.
    private var printableOutline: some View {
        let r = layout.printable
        return Rectangle()
            .strokeBorder(Color.accentColor.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(width: r.width * scale, height: r.height * scale)
            .position(x: r.midX * scale, y: (layout.paperSize.height - r.midY) * scale)
            .opacity(r.size == layout.paperSize ? 0 : 1)
    }
}
