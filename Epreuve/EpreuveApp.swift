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
                Button(L("Ouvrir…", "Open…")) { model.chooseFile() }.keyboardShortcut("o")
                Button(L("Ajouter des fichiers…", "Add Files…")) { model.chooseFile(adding: true) }
                    .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model.document == nil)
            }
            CommandGroup(after: .newItem) {
                Button(L("Infos du document", "Document Info")) { model.showsInfo.toggle() }
                    .keyboardShortcut("i").disabled(model.info == nil)
            }
            CommandGroup(replacing: .printItem) {
                Button(L("Enregistrer la mise en page en PDF…", "Save Layout as PDF…")) { model.exportPDF() }
                    .keyboardShortcut("s").disabled(!model.canPrint)
                Divider()
                Button(model.simulate ? L("Simuler l'impression", "Simulate Printing") : L("Imprimer", "Print")) { model.print() }.keyboardShortcut("p").disabled(!model.canPrint)
                Button(L("Imprimer seulement les versos…", "Print Back Sides Only…")) { model.startBacks() }.disabled(!model.canPrintBacks)
                Button(L("Régler le recto verso manuel…", "Set Up Manual Two-Sided Printing…")) { model.startCalibration() }.disabled(!model.canCalibrate)
            }
        }
    }
}
