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
                    ContentUnavailableView("Aucune page à imprimer", systemImage: "eye.slash",
                                           description: Text("Coche au moins une page dans la colonne de gauche."))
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
                Button { model.chooseFile() } label: { Label("Ouvrir", systemImage: "folder") }
                    .help("Ouvrir des PDF ou des images (⌘O)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showsInfo.toggle() } label: { Label("Infos", systemImage: "info.circle") }
                    .help("Taille et métadonnées du document (⌘I)")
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
                        dropZone("Ouvrir", "doc.badge.plus")
                    } else {
                        dropZone("Ajouter à la suite", "plus.rectangle.on.rectangle")
                        dropZone("Remplacer", "arrow.triangle.2.circlepath")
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
        .alert("Impossible de continuer", isPresented: Binding(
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
            Text("Dépose ici des PDF ou des images").font(.title2)
            Button("Choisir un fichier…", action: open).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}
