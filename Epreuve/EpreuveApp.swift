import SwiftUI

@main
struct EpreuveApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Épreuve", id: "main") {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.openFromFinder($0) }
        }
        .defaultSize(width: 1180, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Ouvrir…") { model.chooseFile() }.keyboardShortcut("o")
                Button("Ajouter des fichiers…") { model.chooseFile(adding: true) }
                    .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model.document == nil)
            }
            CommandGroup(after: .newItem) {
                Button("Infos du document") { model.showsInfo.toggle() }
                    .keyboardShortcut("i").disabled(model.info == nil)
            }
            CommandGroup(replacing: .printItem) {
                Button("Enregistrer la mise en page en PDF…") { model.exportPDF() }
                    .keyboardShortcut("s").disabled(!model.canPrint)
                Divider()
                Button(model.simulate ? "Simuler l'impression" : "Imprimer") { model.print() }.keyboardShortcut("p").disabled(!model.canPrint)
                Button("Imprimer seulement les versos…") { model.startBacks() }.disabled(!model.canPrintBacks)
                Button("Régler le recto verso manuel…") { model.startCalibration() }.disabled(!model.canCalibrate)
            }
        }
    }
}
