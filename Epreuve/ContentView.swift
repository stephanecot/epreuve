import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false
    @State private var width: CGFloat = 0

    private func dropZone(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40))
            Text(title).font(.title2.bold())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3))
    }

    var body: some View {
        HStack(spacing: 0) {
            if let renderer = model.thumbnailRenderer {
                PageStrip(renderer: renderer)
                Divider()
            }
            Group {
                if let layout = model.layout, layout.sides.isEmpty {
                    ContentUnavailableView(L("Aucune page à imprimer", "No pages to print"), systemImage: "eye.slash",
                                           description: Text(L("Coche au moins une page dans la colonne de gauche.", "Check at least one page in the left column.")))
                } else if let layout = model.layout, let renderer = model.renderer {
                    PreviewPane(layout: layout, renderer: renderer, documentID: model.documentID)
                } else {
                    EmptyState { model.chooseFile() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            SettingsPane().frame(width: 310)
        }
        .frame(minWidth: 980, minHeight: 600)
        .navigationTitle(model.title.isEmpty ? "Épreuve" : model.title)
        .navigationSubtitle(model.info?.summary ?? "")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { model.chooseFile() } label: { Label(L("Ouvrir", "Open"), systemImage: "folder") }
                    .help(L("Ouvrir des PDF ou des images (⌘O)", "Open PDFs or images (⌘O)"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showsInfo.toggle() } label: { Label(L("Infos", "Info"), systemImage: "info.circle") }
                    .help(L("Taille et métadonnées du document (⌘I)", "Document size and metadata (⌘I)"))
                    .disabled(model.info == nil)
                    .popover(isPresented: $model.showsInfo, arrowEdge: .bottom) {
                        if let info = model.info { DocumentInfoView(info: info) }
                    }
            }
        }
        .overlay {
            if dropTargeted {
                HStack(spacing: 10) {
                    if model.document == nil {
                        dropZone(L("Ouvrir", "Open"), "doc.badge.plus")
                    } else {
                        dropZone(L("Ajouter à la suite", "Add to the end"), "plus.rectangle.on.rectangle")
                        dropZone(L("Remplacer", "Replace"), "arrow.triangle.2.circlepath")
                    }
                }
                .padding(10).allowsHitTesting(false)
            }
        }
        .background(GeometryReader { geo in Color.clear.onChange(of: geo.size.width, initial: true) { width = $1 } })
        .dropDestination(for: URL.self) { urls, location in
            let accepted = urls.filter(SourceFile.accepts)
            guard !accepted.isEmpty else { return false }
            model.open(accepted, adding: model.document != nil && location.x < width / 2)
            return true
        } isTargeted: { dropTargeted = $0 }
        .alert(L("Impossible de continuer", "Unable to continue"), isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(model.errorMessage ?? "") }
        .sheet(isPresented: Binding(get: { model.manual != nil }, set: { if !$0 { model.manual = nil } })) {
            if let manual = model.manual, let renderer = model.thumbnailRenderer {
                FlipGuide(duplex: manual, renderer: renderer)
            }
        }
        .sheet(isPresented: Binding(get: { model.calibration != nil }, set: { if !$0 { model.calibration = nil } })) {
            if let calibration = model.calibration {
                CalibrationView(calibration: Binding(get: { model.calibration ?? calibration }, set: { model.calibration = $0 }))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPrinters()
        }
    }
}

struct EmptyState: View {
    var open: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.viewfinder").font(.system(size: 54, weight: .light)).foregroundStyle(.secondary)
            Text(L("Dépose ici des PDF ou des images", "Drop PDFs or images here")).font(.title2)
            Button(L("Choisir un fichier…", "Choose a File…"), action: open).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}
