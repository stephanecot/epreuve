import SwiftUI

/// Étape manuelle entre les rectos et les versos, quand l'imprimante ne retourne pas le papier.
struct ManualDuplex: Equatable {
    enum Stage: Equatable { case load, check }
    enum Problem { case upsideDown, wrongFace, wrongPage }
    let layout: SheetLayout
    let driverReverses: Bool            // le pilote imprime la dernière page en premier
    let landscapeLeftLeads: Bool        // en paysage, quel côté de la page se trouve en tête
    private(set) var path: PaperPath
    private(set) var stage = Stage.load
    private(set) var pending: [Int]     // feuilles dont le verso reste à faire, dans l'ordre où elles seront prises
    private(set) var trial: [Int] = []
    private(set) var spoiled: [Int] = []
    private(set) var lastProblem: Problem?
    let topAsPrinted: Int               // feuille visible sur le dessus de la pile qui vient de sortir

    init(layout: SheetLayout, copies: Int, driverReverses: Bool, path: PaperPath, landscapeLeftLeads: Bool = true) {
        self.layout = layout
        self.driverReverses = driverReverses
        self.landscapeLeftLeads = landscapeLeftLeads
        self.path = path
        let all = Array(repeating: Array(0..<((layout.sides.count + 1) / 2)), count: copies).flatMap { $0 }
        let printed = driverReverses ? all.reversed() : all
        topAsPrinted = printed.last ?? 0    // chaque feuille sort par-dessus la précédente
        let flips = path.printsOnVisibleSide == path.outputFaceUp
        pending = flips != path.picksFromBack ? printed : printed.reversed()
    }

    /// Faut-il retourner la pile, ou seulement la remettre telle quelle ?
    var flips: Bool { path.printsOnVisibleSide == path.outputFaceUp }
    var topOnceLoaded: Int { (path.picksFromBack ? pending.last : pending.first) ?? 0 }

    /// Bord de la page recto à placer au repère du bac (en bas, ou au fond du tiroir).
    var edge: PageEdge {
        let lead: PageEdge = !layout.landscape ? .top : landscapeLeftLeads ? .left : .right
        // Relié sur le bord long, le verso a la même tête que le recto ; sur le bord court, c'est l'inverse.
        return path.topEntersFirst == layout.bindsOnLongEdge ? lead : lead.opposite
    }

    func front(_ sheet: Int) -> SheetSide { layout.sides[sheet * 2] }
    func back(_ sheet: Int) -> SheetSide {
        sheet * 2 + 1 < layout.sides.count ? layout.sides[sheet * 2 + 1] : SheetSide(placements: [])
    }

    /// Faces à envoyer pour des feuilles données : le pilote inverse l'ordre, on en tient compte.
    func job(_ sheets: [Int]) -> [SheetSide] { (driverReverses ? sheets.reversed() : sheets).map(back) }

    /// Essai : les premières feuilles prises, jusqu'à un verso non vide.
    var nextTrial: [Int] {
        let n = pending.firstIndex { !back($0).placements.isEmpty } ?? pending.count - 1
        return Array(pending.prefix(n + 1))
    }

    mutating func trialSent() {
        trial = nextTrial
        pending.removeFirst(trial.count)
        stage = .check
    }

    /// L'essai est raté : on corrige le trajet du papier et on repart avec les feuilles encore dans le bac.
    mutating func correct(_ problem: Problem) {
        switch problem {
        case .upsideDown:
            spoiled += trial
            path.topEntersFirst.toggle()
        case .wrongFace:
            spoiled += trial
            path.printsOnVisibleSide.toggle()
            pending.reverse()           // retourner la pile inverse son ordre
        case .wrongPage:
            // L'autre extrémité de la pile a été prise : ce sont ses feuilles qui sont perdues.
            path.picksFromBack.toggle()
            let full = Array(pending.reversed() + trial.reversed())
            spoiled += full.prefix(trial.count)
            pending = Array(full.dropFirst(trial.count))
        }
        trial = []
        lastProblem = problem
        stage = .load
    }

    func pages(_ sheets: [Int]) -> String {
        let numbers = sheets.flatMap { (front($0).placements + back($0).placements).map { $0.pageIndex + 1 } }
        return Set(numbers).sorted().map(String.init).joined(separator: ", ")
    }
}

struct FlipGuide: View {
    @EnvironmentObject var model: AppModel
    let duplex: ManualDuplex
    let renderer: PreviewRenderer

    private var upright: Bool { duplex.path.tray == .upright }
    private var target: VerticalEdge { upright ? .bottom : .top }
    private var loadedFace: PhysicalSheet.Face { duplex.path.printsOnVisibleSide ? .blank : .printed }
    private var edgePlace: String { upright ? L("en bas", "at the bottom") : L("au fond", "at the back") }

    private func pageName(_ sheet: Int) -> String {
        guard let name = duplex.front(sheet).pageNames else { return L("Page vide", "Empty page") }
        return "P" + name.dropFirst()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if duplex.stage == .load { load } else { check }
        }
        .padding(24)
        .frame(width: 760)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Retourner la pile

    @ViewBuilder private var load: some View {
        Text(L("Retourne la pile pour imprimer les versos", "Flip the stack to print the back sides")).font(.title2.bold())
        if duplex.lastProblem == nil {
            Text(.init(L("Attends que tous les rectos soient sortis. Le bord orange, c'est **\(duplex.edge.label)**.",
                         "Wait until all the front sides are out. The orange edge is **\(duplex.edge.label)**.")))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label(L("Consigne corrigée et retenue pour cette imprimante. Pages à refaire : \(duplex.pages(duplex.spoiled)).",
                    "Instructions corrected and saved for this printer. Pages to print again: \(duplex.pages(duplex.spoiled))."),
                  systemImage: "checkmark.circle").foregroundStyle(.orange)
        }
        HStack(alignment: .top, spacing: 14) {
            if let problem = duplex.lastProblem {
                VStack(alignment: .leading, spacing: 12) {
                    Text(correction(problem)).font(.title3)
                    Text(.init(L("Le bord orange, c'est **\(duplex.edge.label)**.", "The orange edge is **\(duplex.edge.label)**.")))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                panel("1", L("Oriente la pile", "Position the stack"), L(
                    (duplex.path.outputFaceUp ? "\(pageName(duplex.topAsPrinted)) est dessus" : "Le dos des feuilles est dessus")
                        + ", bord orange \(upright ? "devant toi" : "loin de toi").",
                    (duplex.path.outputFaceUp ? "\(pageName(duplex.topAsPrinted)) on top" : "Backs of the sheets on top")
                        + ", orange edge \(upright ? "toward you" : "away from you").")) {
                    sheet(duplex.topAsPrinted, duplex.path.outputFaceUp ? .printed : .blank, stacked: true)
                }
                panel("2", duplex.flips ? L("Retourne tout d'un bloc", "Flip it all at once") : L("Ne la retourne pas", "Don't flip it"), duplex.flips
                      ? L("Comme la page d'un livre. Le bord orange reste à sa place.", "Like the page of a book. The orange edge stays in place.") : L("La pile est déjà du bon côté.", "The stack is already the right way up.")) {
                    ZStack {
                        sheet(duplex.topOnceLoaded, loadedFace, stacked: true)
                        if duplex.flips {
                            Image(systemName: "arrow.left").font(.system(size: 44, weight: .bold)).foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }
            panel(duplex.lastProblem == nil ? "3" : "→", L("Remets-la dans le bac", "Put it back in the tray"),
                  L("\(loadedFace == .blank ? "Face blanche" : "Face imprimée") \(upright ? "vers toi" : "vers le haut"), bord orange \(edgePlace).",
                    "\(loadedFace == .blank ? "Blank side" : "Printed side") \(upright ? "facing you" : "facing up"), orange edge \(edgePlace).")) {
                TrayDrawing(upright: upright) { sheet(duplex.topOnceLoaded, loadedFace, stacked: false) }
            }
        }
        Text(L("Ne change pas l'ordre des feuilles. L'essai utilise \(duplex.nextTrial.count == 1 ? "une seule feuille" : "\(duplex.nextTrial.count) feuilles") : laisse toute la pile dans le bac.",
               "Keep the sheets in the same order. The test uses \(duplex.nextTrial.count == 1 ? "only one sheet" : "\(duplex.nextTrial.count) sheets"): leave the whole stack in the tray."))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button(L("Annuler", "Cancel"), role: .cancel) { model.manual = nil }.keyboardShortcut(.cancelAction)
            Button(L("Refaire le réglage…", "Redo setup…")) { model.startCalibration() }.disabled(!model.canCalibrate)
            Spacer()
            // Proposé seulement quand un essai a déjà réussi sur cette imprimante : toute la pile est en jeu.
            if model.trialSucceeded { Button(L("Tout imprimer sans essai", "Print all without a test")) { model.printRemainingBacks() } }
            Button(L("Essayer avec une feuille", "Test with one sheet")) { model.printTrial() }.keyboardShortcut(.defaultAction)
        }
    }

    private func correction(_ problem: ManualDuplex.Problem) -> String {
        switch problem {
        case .upsideDown: L("Reprends la pile dans le bac et fais-la pivoter d'un demi-tour, sans la retourner.", "Take the stack out of the tray and turn it half a turn, without flipping it.")
        case .wrongFace: L("Reprends la pile dans le bac et retourne-la comme la page d'un livre.", "Take the stack out of the tray and flip it like the page of a book.")
        case .wrongPage: L("Laisse la pile dans le bac, dans le même sens. Seul l'ordre d'impression change.", "Leave the stack in the tray as it is. Only the print order changes.")
        }
    }

    private func sheet(_ n: Int, _ face: PhysicalSheet.Face, stacked: Bool) -> some View {
        PhysicalSheet(side: duplex.front(n), layout: duplex.layout, renderer: renderer, face: face,
                      edge: duplex.edge, place: target, stacked: stacked)
    }

    // MARK: - Contrôler l'essai

    @ViewBuilder private var check: some View {
        let sheet = duplex.trial.last ?? 0
        Text(L("Regarde la feuille d'essai", "Check the test sheet")).font(.title2.bold())
        Text(duplex.layout.duplex == .book
             ? L("Tourne-la par le côté, comme un livre. Tu dois voir exactement ceci, dans le bon sens des deux côtés :", "Turn it sideways, like a book. You should see exactly this, the right way up on both sides:")
             : L("Tourne-la par le haut, comme un calepin. Tu dois voir exactement ceci, dans le bon sens des deux côtés :", "Turn it over the top, like a notepad. You should see exactly this, the right way up on both sides:"))
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 24) {
            Spacer()
            expected(L("Recto", "Front"), duplex.front(sheet))
            expected(L("Verso", "Back"), duplex.back(sheet))
            Spacer()
        }
        HStack {
            Button(L("Arrêter là", "Stop here"), role: .cancel) { model.manual = nil }.keyboardShortcut(.cancelAction)
            Menu(L("Ce n'est pas bon", "Something's wrong")) {
                Button(L("Le verso est à l'envers", "The back side is upside down")) { model.correctManual(.upsideDown) }
                Button(L("Le verso est sur la face déjà imprimée", "The back side was printed on the front side")) { model.correctManual(.wrongFace) }
                Button(L("Ce n'est pas la bonne page au verso", "The wrong page is on the back")) { model.correctManual(.wrongPage) }
            }
            .fixedSize()
            Spacer()
            if duplex.pending.isEmpty {
                Button(L("C'est bon, terminé", "Looks good, done")) { model.confirmTrial(); model.manual = nil }.keyboardShortcut(.defaultAction)
            } else {
                Button(L("C'est bon, imprimer le reste (\(duplex.pending.count))", "Looks good, print the rest (\(duplex.pending.count))")) { model.confirmTrial(); model.printRemainingBacks() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func expected(_ name: String, _ side: SheetSide) -> some View {
        VStack(spacing: 8) {
            SheetImage(side: side, layout: duplex.layout, renderer: renderer)
                .frame(width: duplex.layout.landscape ? 270 : 190, height: duplex.layout.landscape ? 190 : 270)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            Text(name + (side.placements.first.map { " · page \($0.pageIndex + 1)" } ?? "")).foregroundStyle(.secondary)
        }
    }

    private func panel(_ number: String, _ title: String, _ text: String, @ViewBuilder drawing: () -> some View) -> some View {
        VStack(spacing: 10) {
            drawing().frame(height: 250)
            HStack(spacing: 6) {
                Text(number).font(.headline).frame(width: 22, height: 22)
                    .background(Color.accentColor, in: Circle()).foregroundStyle(.white)
                Text(title).font(.headline)
            }
            Text(text).font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Rendu d'une face, avec le même dessin que l'aperçu.
struct SheetImage: View {
    let side: SheetSide
    let layout: SheetLayout
    let renderer: PreviewRenderer
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.white
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
        }
        .task(id: side) {
            image = await renderer.render(side, layout: layout,
                                          pixelsPerPoint: 600 / max(layout.paperSize.width, layout.paperSize.height))?.image
        }
    }
}

enum PageEdge: Equatable {
    case top, bottom, left, right
    var opposite: PageEdge {
        switch self { case .top: .bottom; case .bottom: .top; case .left: .right; case .right: .left }
    }
    var label: String {
        switch self {
        case .top: L("le haut des pages", "the top of the pages")
        case .bottom: L("le bas des pages", "the bottom of the pages")
        case .left: L("le côté gauche des pages", "the left side of the pages")
        case .right: L("le côté droit des pages", "the right side of the pages")
        }
    }
    /// Rotation (sens horaire) qui amène ce bord en bas du dessin.
    var degreesToBottom: Double {
        switch self { case .bottom: 0; case .top: 180; case .left: -90; case .right: 90 }
    }
}

/// La feuille vue par l'utilisateur, le bord orange étant celui à placer au repère du bac.
struct PhysicalSheet: View {
    enum Face: Equatable { case printed, blank }
    let side: SheetSide
    let layout: SheetLayout
    let renderer: PreviewRenderer
    let face: Face
    let edge: PageEdge
    let place: VerticalEdge
    let stacked: Bool
    private let w: CGFloat = 148, h: CGFloat = 209

    var body: some View {
        ZStack {
            if stacked {
                ForEach([3, 2, 1], id: \.self) { i in
                    Rectangle().fill(.white).overlay(Rectangle().stroke(.gray.opacity(0.5), lineWidth: 0.5))
                        .frame(width: w, height: h).offset(x: CGFloat(i) * 3, y: CGFloat(i) * 3)
                }
            }
            content.frame(width: w, height: h).background(.white)
                .overlay(alignment: place == .bottom ? .bottom : .top) { Color.orange.frame(height: 8) }
                .overlay(Rectangle().stroke(.gray.opacity(0.6), lineWidth: 0.5))
        }
        .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
    }

    @ViewBuilder private var content: some View {
        let printed = SheetImage(side: side, layout: layout, renderer: renderer)
            .frame(width: layout.landscape ? h : w, height: layout.landscape ? w : h)
            .rotationEffect(.degrees(edge.degreesToBottom + (place == .bottom ? 0 : 180)))
            .frame(width: w, height: h)
        if face == .printed {
            printed
        } else {
            // Le recto par transparence, en miroir, comme à travers du papier fin.
            ZStack {
                printed.scaleEffect(x: -1, y: 1).opacity(0.13)
                Text(L("Face\nblanche", "Blank\nside")).font(.callout.bold()).multilineTextAlignment(.center)
                    .foregroundStyle(Color.gray).offset(y: -70)
            }
        }
    }
}

struct TrayDrawing<Content: View>: View {
    let upright: Bool
    @ViewBuilder let sheet: () -> Content
    var body: some View {
        ZStack(alignment: upright ? .bottom : .top) {
            RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.35)).frame(width: 172, height: 190).offset(y: upright ? -40 : 40)
            sheet().offset(y: upright ? -26 : 26)
            RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.28)).frame(width: 206, height: 22)
                .overlay(Text(upright ? L("Imprimante", "Printer") : L("Fond du tiroir", "Back of the drawer")).font(.caption).foregroundStyle(.white))
            Image(systemName: upright ? "arrow.down" : "arrow.up").font(.system(size: 40, weight: .bold))
                .foregroundStyle(Color.accentColor).offset(y: upright ? -80 : 80)
        }
        .frame(height: 250, alignment: upright ? .bottom : .top)
    }
}
