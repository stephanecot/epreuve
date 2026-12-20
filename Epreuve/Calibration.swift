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
        text(L("▲ HAUT ▲", "▲ TOP ▲"), size.height * 0.84, 44)
        text(L("Page de réglage", "Setup page"), size.height * 0.5, 22)
        text(L("▼ BAS ▼", "▼ BOTTOM ▼"), size.height * 0.08, 44)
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
            Text(L("Régler le recto verso", "Set up two-sided printing")).font(.title2.bold())
            if calibration.printed { questions } else { prepare }
        }
        .padding(24).frame(width: 560).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var prepare: some View {
        Text(L("\(model.printer?.name ?? "Cette imprimante") ne retourne pas le papier seule. Une page de réglage suffit pour apprendre comment elle le prend. Ce réglage n'est à faire qu'une fois.",
               "\(model.printer?.name ?? "This printer") can't flip the paper itself. One setup page is enough to learn how it feeds paper. You only need to do this once."))
            .fixedSize(horizontal: false, vertical: true)
        Text(L("1. Comment est le bac ?", "1. What kind of tray is it?")).font(.headline)
        Picker(L("Bac", "Tray"), selection: $calibration.path.tray) {
            Text(L("Vertical, la feuille est debout", "Upright, the sheet stands up")).tag(PaperPath.Tray.upright)
            Text(L("Tiroir, la feuille est à plat", "Drawer, the sheet lies flat")).tag(PaperPath.Tray.drawer)
        }
        .pickerStyle(.segmented).labelsHidden()
        Text(L("2. Mets deux feuilles blanches, marquées d'une croix et d'un rond", "2. Load two blank sheets, marked with a cross and a circle")).font(.headline)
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
            Text(.init(L("La croix sur la feuille \(upright ? "de devant" : "du dessus"), le rond sur l'autre. Dessine-les sur la face que tu vois quand la feuille est dans le bac, près du bord **\(upright ? "du bas, celui qui entre dans l'imprimante" : "du fond, le plus loin de toi")**.",
                         "Put the cross on the \(upright ? "front" : "top") sheet and the circle on the other one. Draw them on the side you see when the sheet is in the tray, near the **\(upright ? "bottom edge, the one that enters the printer" : "back edge, the farthest from you")**.")))
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button(L("Annuler", "Cancel"), role: .cancel) { model.calibration = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            if calibration.next != .nothing { Button(L("Passer", "Skip")) { model.finishCalibration(saving: false) } }
            Button(L("Imprimer la page de réglage", "Print the setup page")) { model.printCalibrationPage() }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var questions: some View {
        Text(L("Attends la feuille, regarde comment elle sort, puis réponds :", "Wait for the sheet, watch how it comes out, then answer:"))
        question(L("La feuille imprimée porte…", "The printed sheet has…"), L("la croix", "the cross"), L("le rond", "the circle"), $frontSheet)
        question(L("Cette marque est…", "That mark is…"), L("du même côté que le texte", "on the same side as the text"), L("au dos du texte", "on the back of the text"), $sameSide)
        question(L("Elle est près du mot…", "It is near the word…"), L("HAUT", "TOP"), L("BAS", "BOTTOM"), $nearTop)
        question(L("En sortant, la feuille montrait…", "As it came out, the sheet showed…"), L("le texte", "the text"), L("l'autre face", "the other side"), $faceUp)
        HStack {
            Button(L("Recommencer", "Start over")) { calibration.printed = false }
            Spacer()
            Button(L("Enregistrer", "Save")) {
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
