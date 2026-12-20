import SwiftUI

struct SettingsPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    printerSection
                    Divider()
                    if model.hasSpreads {
                        tiles(L("Doubles pages", "Spreads"), $model.settings.splitSpreads, [
                            (false, L("Entières", "Whole"), "book.pages"), (true, L("Séparées", "Split"), "rectangle.portrait.on.rectangle.portrait")])
                    }
                    tiles("Orientation", $model.settings.orientation, [
                        (.auto, "Auto", "wand.and.stars"), (.portrait, "Portrait", "rectangle.portrait"),
                        (.landscape, L("Paysage", "Landscape"), "rectangle")])
                    posterSection
                    if model.settings.poster == .off {
                    duplexSection
                    tiles(L("Pages par feuille", "Pages per sheet"), $model.settings.pagesPerSheet, [
                        (1, "1", "rectangle.portrait"), (2, "2", "rectangle.split.2x1"),
                        (4, "4", "rectangle.split.2x2"), (6, "6", "rectangle.split.3x1"),
                        (9, "9", "rectangle.split.3x3")])
                    if model.settings.pagesPerSheet > 1 {
                        Toggle(L("Encadrer chaque page", "Draw a border around each page"), isOn: $model.settings.drawBorders)
                    } else {
                        scaleSection
                    }
                    }
                    if model.settings.poster != .off || model.settings.pagesPerSheet > 1 || model.settings.scaleMode == .fit { marginSection }
                    if model.files.count > 1 && model.settings.poster == .off && !model.mixesFiles {
                        Toggle(L("Commencer chaque fichier sur une nouvelle feuille", "Start each file on a new sheet"), isOn: $model.settings.separateFiles)
                    }
                    pagesSection
                }
                .padding(18)
            }
            .disabled(model.document == nil)
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var printerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("Imprimante", "Printer"))
            if model.printers.isEmpty {
                Text(L("Aucune imprimante. Ajoute-en une dans Réglages Système.", "No printer. Add one in System Settings.")).foregroundStyle(.secondary)
            } else {
                Picker(L("Imprimante", "Printer"), selection: $model.printerID) {
                    ForEach(model.printers) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker(L("Papier", "Paper"), selection: $model.paperID) {
                    ForEach(model.printer?.papers ?? []) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            Text(L("Couleur", "Color")).font(.headline).padding(.top, 8)
            if model.supportsColor {
                Picker(L("Couleur", "Color"), selection: $model.settings.grayscale) {
                    Text(L("Couleur", "Color")).tag(false)
                    Text(L("Noir et blanc", "Black & white")).tag(true)
                }
                .pickerStyle(.segmented)
            } else {
                Text(L("Cette imprimante imprime en noir et blanc.", "This printer prints in black and white.")).font(.callout).foregroundStyle(.secondary)
            }
            if let option = model.printer?.driver.quality {
                Text(option.title).font(.headline).padding(.top, 8)
                let picker = Picker(option.title, selection: Binding(
                    get: { model.settings.quality ?? option.defaultChoice }, set: { model.settings.quality = $0 })) {
                        ForEach(option.choices) { Text($0.label).tag($0.id) }
                    }
                // Des boutons si tout tient, un menu pour les pilotes qui ont beaucoup de choix.
                if option.choices.count <= 4 && option.choices.reduce(0, { $0 + $1.label.count }) <= 34 {
                    picker.pickerStyle(.segmented)
                } else {
                    picker.pickerStyle(.menu)
                }
            }
        }
        .labelsHidden()
    }

    private var duplexSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            tiles(L("Recto verso", "Two-sided"), $model.settings.duplex, [
                (.off, L("Non", "Off"), "doc"), (.book, L("Livre", "Book"), "book"), (.notepad, L("Calepin", "Notepad"), "note.text")])
            if model.settings.duplex != .off {
                Text(model.settings.duplex == .book ? L("Les feuilles se tournent par le côté.", "Sheets turn sideways.") : L("Les feuilles se tournent par le haut.", "Sheets turn over the top."))
                    .font(.callout).foregroundStyle(.secondary)
                if model.manualDuplex {
                    Label(L("Cette imprimante ne retourne pas le papier seule. Je te guiderai pour retourner la pile.", "This printer can't flip the paper itself. You'll be guided to flip the stack."),
                          systemImage: "hand.raised")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var posterSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            tiles(L("Affiche sur plusieurs feuilles", "Poster over several sheets"), $model.settings.poster, [
                (.off, L("Non", "Off"), "doc"), (.actual, L("Taille réelle", "Actual size"), "ruler"), (.sheets, L("Agrandir", "Enlarge"), "square.grid.2x2")])
            if model.settings.poster == .sheets {
                Stepper(value: $model.settings.posterSheets, in: 1...10) {
                    Text(L("Largeur : \(model.settings.posterSheets) feuille\(model.settings.posterSheets > 1 ? "s" : "")",
                           "Width: \(model.settings.posterSheets) sheet\(model.settings.posterSheets > 1 ? "s" : "")"))
                }
            }
            if model.settings.poster != .off {
                if let placement = model.layout?.sides.first?.placements.first, let tile = placement.tile,
                   let renderer = model.thumbnailRenderer {
                    PosterMap(placement: placement, tile: tile, renderer: renderer, documentID: model.documentID)
                }
                HStack {
                    Text(L("Collage", "Overlap"))
                    Slider(value: $model.settings.posterOverlapMM, in: 0...25).accessibilityLabel(L("Bande de collage", "Overlap strip"))
                    Text("\(Int(model.settings.posterOverlapMM.rounded())) mm").monospacedDigit().frame(width: 46, alignment: .trailing)
                }
                Text(L("Coupe les marges gauche et haute de chaque feuille, puis colle-la sur le pointillé de la précédente.", "Cut the left and top margins off each sheet, then glue it along the dotted line of the previous one."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scaleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            tiles(L("Taille", "Size"), $model.settings.scaleMode, [
                (.fit, L("Ajuster", "Fit"), "arrow.up.left.and.arrow.down.right"), (.actual, L("Réelle", "Actual"), "ruler"),
                (.custom, L("Choisir", "Custom"), "percent")])
            if model.settings.scaleMode == .custom {
                HStack {
                    Slider(value: $model.settings.customPercent, in: 10...200)
                        .accessibilityLabel(L("Échelle", "Scale"))
                    Text(L("\(Int(model.settings.customPercent.rounded())) %", "\(Int(model.settings.customPercent.rounded()))%")).monospacedDigit().frame(width: 50, alignment: .trailing)
                }
            }
        }
    }

    private var marginSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("Marges", "Margins"))
            HStack {
                Slider(value: $model.settings.marginMM, in: 0...40).accessibilityLabel(L("Marges", "Margins"))
                Text(model.settings.marginMM < 0.5 ? "Minimum" : "\(Int(model.settings.marginMM.rounded())) mm")
                    .monospacedDigit().frame(width: 66, alignment: .trailing)
            }
        }
    }

    private var pagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("Pages à imprimer", "Pages to print"))
            TextField(L("Toutes, ou par exemple 1-3, 5", "All, or for example 1-3, 5"), text: $model.settings.rangeText)
                .textFieldStyle(.roundedBorder)
            if !model.rangeIsValid {
                Text(L("Indique des pages entre 1 et \(model.pageCount).", "Enter pages between 1 and \(model.pageCount).")).font(.callout).foregroundStyle(.red)
            }
            Picker("", selection: $model.settings.subset) {
                Text(L("Toutes", "All")).tag(PageSubset.all)
                Text(L("Impaires", "Odd")).tag(PageSubset.odd)
                Text(L("Paires", "Even")).tag(PageSubset.even)
            }
            .pickerStyle(.segmented).labelsHidden()
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper(value: $model.settings.copies, in: 1...99) {
                HStack { Text("Copies"); Spacer(); Text("\(model.settings.copies)").monospacedDigit() }
            }
            Text(summary).font(.callout).foregroundStyle(.secondary)
            Toggle(isOn: $model.simulate) {
                Text(L("Simuler sans papier", "Simulate without paper"))
            }
            .help(L("Crée un PDF des feuilles au lieu de les envoyer à l'imprimante", "Creates a PDF of the sheets instead of sending them to the printer"))
            Button { model.print() } label: {
                Label(model.simulate ? L("Simuler l'impression", "Simulate printing") : L("Imprimer", "Print"),
                      systemImage: model.simulate ? "doc.text.magnifyingglass" : "printer").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!model.canPrint)
        }
        .padding(18)
    }

    private var summary: String {
        guard let l = model.layout else { return L("Aucun document ouvert", "No document open") }
        let sheets = l.sheetCount * model.settings.copies
        var parts = [L("\(sheets) feuille\(sheets > 1 ? "s" : "")", "\(sheets) sheet\(sheets == 1 ? "" : "s")"), l.landscape ? L("paysage", "landscape") : "portrait"]
        if let scale = l.sides.first?.placements.first?.scale { parts.append(L("échelle \(Int((scale * 100).rounded())) %", "scale \(Int((scale * 100).rounded()))%")) }
        return parts.joined(separator: " · ")
    }

    private func heading(_ t: String) -> some View { Text(t).font(.headline) }

    private func tiles<V: Hashable>(_ title: String, _ value: Binding<V>, _ options: [(V, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(title)
            HStack(spacing: 6) {
                ForEach(options, id: \.0) { option in
                    let selected = value.wrappedValue == option.0
                    Button { value.wrappedValue = option.0 } label: {
                        VStack(spacing: 5) {
                            Image(systemName: option.2).font(.system(size: 17)).frame(height: 20)
                            Text(option.1).font(.callout)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("\(title) : \(option.1)", "\(title): \(option.1)"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
