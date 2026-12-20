import SwiftUI

/// L'affiche une fois assemblée, avec le découpage en feuilles.
struct PosterMap: View {
    let placement: Placement
    let tile: Tile
    let renderer: PreviewRenderer
    let documentID: UUID
    @State private var image: CGImage?

    private struct Key: Equatable { var source: SourcePage, doc: UUID }

    var body: some View {
        let poster = placement.frame.size
        // Les dernières feuilles peuvent dépasser de l'affiche : on dessine toute la surface de papier.
        let step = CGSize(width: placement.clip.width - tile.overlap, height: placement.clip.height - tile.overlap)
        let total = CGSize(width: step.width * CGFloat(tile.columns) + tile.overlap,
                           height: step.height * CGFloat(tile.rows) + tile.overlap)
        let k = min(274 / total.width, 220 / total.height)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.white
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .frame(width: poster.width * k, height: poster.height * k)
                }
                ForEach(0..<(tile.columns * tile.rows), id: \.self) { i in
                    let c = i % tile.columns, r = i / tile.columns
                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 1)
                        .overlay(alignment: .topLeading) {
                            if tile.columns * tile.rows <= 40 {
                                Text(Tile.name(column: c, row: r)).font(.caption2.bold()).foregroundStyle(.white)
                                    .padding(.horizontal, 4).background(Color.accentColor)
                            }
                        }
                        .frame(width: (step.width + (c == tile.columns - 1 ? tile.overlap : 0)) * k,
                               height: (step.height + (r == tile.rows - 1 ? tile.overlap : 0)) * k)
                        .offset(x: CGFloat(c) * step.width * k, y: CGFloat(r) * step.height * k)
                }
            }
            .frame(width: total.width * k, height: total.height * k, alignment: .topLeading)
            .clipped()
            Text(L("Page \(placement.pageIndex + 1) : \(DocumentInfo.sizeName(poster)), \(tile.columns) × \(tile.rows) feuilles",
                   "Page \(placement.pageIndex + 1): \(DocumentInfo.sizeName(poster)), \(tile.columns) × \(tile.rows) sheets"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: Key(source: placement.source, doc: documentID)) {
            image = await renderer.thumbnail(placement.source, maxPixels: 600)
        }
    }
}
