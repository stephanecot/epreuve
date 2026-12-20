import PDFKit
import SwiftUI

/// Réglage du recto verso manuel : deux feuilles marquées, une seule imprimée. Quatre questions suffisent à décrire n'importe quel bac.
struct Calibration: Equatable {
    enum Next { case nothing, print, backs }
    var next: Next
    var path = PaperPath()
    var printed = false

    /// Page imprimée : elle dit où se trouve son haut et quelle face a été imprimée.
    static func page(size: CGSize) -> PDFDocument? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        func text(_ s: String, _ y: CGFloat, _ points: CGFloat) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont.boldSystemFont(ofSize: points), .foregroundColor: NSColor.black])
            a.draw(at: CGPoint(x: (size.width - a.size().width) / 2, y: y))
        }
        text("▲ HAUT ▲", size.height * 0.84, 44)
        text("Page de réglage", size.height * 0.5, 22)
        text("▼ BAS ▼", size.height * 0.08, 44)
        NSGraphicsContext.current = old
        ctx.endPDFPage(); ctx.closePDF()
        return PDFDocument(data: data as Data)
    }
}

struct CalibrationView: View {
    @EnvironmentObject var model: AppModel
    @Binding var calibration: Calibration
    @State private var frontSheet: Bool?
    @State private var sameSide: Bool?
    @State private var nearTop: Bool?
    @State private var faceUp: Bool?

    private var upright: Bool { calibration.path.tray == .upright }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Régler le recto verso").font(.title2.bold())
            if calibration.printed { questions } else { prepare }
        }
        .padding(24).frame(width: 560).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var prepare: some View {
        Text("\(model.printer?.name ?? "Cette imprimante") ne retourne pas le papier seule. Une page de réglage suffit pour apprendre comment elle le prend. Ce réglage n'est à faire qu'une fois.")
            .fixedSize(horizontal: false, vertical: true)
        Text("1. Comment est le bac ?").font(.headline)
        Picker("Bac", selection: $calibration.path.tray) {
            Text("Vertical, la feuille est debout").tag(PaperPath.Tray.upright)
            Text("Tiroir, la feuille est à plat").tag(PaperPath.Tray.drawer)
        }
        .pickerStyle(.segmented).labelsHidden()
        Text("2. Mets deux feuilles blanches, marquées d'une croix et d'un rond").font(.headline)
        HStack(spacing: 20) {
            ZStack(alignment: upright ? .bottom : .top) {
                Rectangle().fill(.white).frame(width: 105, height: 148).shadow(radius: 3)
                Text("✕").font(.system(size: 30, weight: .bold)).foregroundStyle(.orange).padding(8)
            }
            .background(alignment: .topLeading) {
                // La seconde feuille dépasse derrière la première.
                ZStack(alignment: upright ? .bottomTrailing : .topTrailing) {
                    Rectangle().fill(Color(white: 0.9)).frame(width: 105, height: 148).shadow(radius: 3)
                    Text("○").font(.system(size: 26, weight: .bold)).foregroundStyle(.orange).padding(2)
                }
                .offset(x: 30, y: -8)
            }
            .padding(.trailing, 30).padding(.top, 8)
            Text("La croix sur la feuille \(upright ? "de devant" : "du dessus"), le rond sur l'autre. Dessine-les sur la face que tu vois quand la feuille est dans le bac, près du bord **\(upright ? "du bas, celui qui entre dans l'imprimante" : "du fond, le plus loin de toi")**.")
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("Annuler", role: .cancel) { model.calibration = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            if calibration.next != .nothing { Button("Passer") { model.finishCalibration(saving: false) } }
            Button("Imprimer la page de réglage") { model.printCalibrationPage() }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var questions: some View {
        Text("Attends la feuille, regarde comment elle sort, puis réponds :")
        question("La feuille imprimée porte…", "la croix", "le rond", $frontSheet)
        question("Cette marque est…", "du même côté que le texte", "au dos du texte", $sameSide)
        question("Elle est près du mot…", "HAUT", "BAS", $nearTop)
        question("En sortant, la feuille montrait…", "le texte", "l'autre face", $faceUp)
        HStack {
            Button("Recommencer") { calibration.printed = false }
            Spacer()
            Button("Enregistrer") {
                calibration.path.picksFromBack = frontSheet == false
                calibration.path.printsOnVisibleSide = sameSide == true
                calibration.path.topEntersFirst = nearTop == true
                calibration.path.outputFaceUp = faceUp == true
                model.finishCalibration(saving: true)
            }
            .keyboardShortcut(.defaultAction).disabled(frontSheet == nil || sameSide == nil || nearTop == nil || faceUp == nil)
        }
    }

    private func question(_ title: String, _ yes: String, _ no: String, _ value: Binding<Bool?>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Picker(title, selection: value) {
                Text(yes).tag(Optional(true))
                Text(no).tag(Optional(false))
            }
            .pickerStyle(.segmented).labelsHidden()
        }
    }
}
