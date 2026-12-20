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
                        tiles("Doubles pages", $model.settings.splitSpreads, [
                            (false, "Entières", "book.pages"), (true, "Séparées", "rectangle.portrait.on.rectangle.portrait")])
                    }
                    tiles("Orientation", $model.settings.orientation, [
                        (.auto, "Auto", "wand.and.stars"), (.portrait, "Portrait", "rectangle.portrait"),
                        (.landscape, "Paysage", "rectangle")])
                    posterSection
                    if model.settings.poster == .off {
                    duplexSection
                    tiles("Pages par feuille", $model.settings.pagesPerSheet, [
                        (1, "1", "rectangle.portrait"), (2, "2", "rectangle.split.2x1"),
                        (4, "4", "rectangle.split.2x2"), (6, "6", "rectangle.split.3x1"),
                        (9, "9", "rectangle.split.3x3")])
                    if model.settings.pagesPerSheet > 1 {
                        Toggle("Encadrer chaque page", isOn: $model.settings.drawBorders)
                    } else {
                        scaleSection
                    }
                    }
                    if model.settings.poster != .off || model.settings.pagesPerSheet > 1 || model.settings.scaleMode == .fit { marginSection }
                    if model.files.count > 1 && model.settings.poster == .off && !model.mixesFiles {
                        Toggle("Commencer chaque fichier sur une nouvelle feuille", isOn: $model.settings.separateFiles)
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
            heading("Imprimante")
            if model.printers.isEmpty {
                Text("Aucune imprimante. Ajoute-en une dans Réglages Système.").foregroundStyle(.secondary)
            } else {
                Picker("Imprimante", selection: $model.printerID) {
                    ForEach(model.printers) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Papier", selection: $model.paperID) {
                    ForEach(model.printer?.papers ?? []) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            Text("Couleur").font(.headline).padding(.top, 8)
            if model.supportsColor {
                Picker("Couleur", selection: $model.settings.grayscale) {
                    Text("Couleur").tag(false)
                    Text("Noir et blanc").tag(true)
                }
                .pickerStyle(.segmented)
            } else {
                Text("Cette imprimante imprime en noir et blanc.").font(.callout).foregroundStyle(.secondary)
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
            tiles("Recto verso", $model.settings.duplex, [
                (.off, "Non", "doc"), (.book, "Livre", "book"), (.notepad, "Calepin", "note.text")])
            if model.settings.duplex != .off {
                Text(model.settings.duplex == .book ? "Les feuilles se tournent par le côté." : "Les feuilles se tournent par le haut.")
                    .font(.callout).foregroundStyle(.secondary)
                if model.manualDuplex {
                    Label("Cette imprimante ne retourne pas le papier seule. Je te guiderai pour retourner la pile.",
                          systemImage: "hand.raised")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var posterSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            tiles("Affiche sur plusieurs feuilles", $model.settings.poster, [
                (.off, "Non", "doc"), (.actual, "Taille réelle", "ruler"), (.sheets, "Agrandir", "square.grid.2x2")])
            if model.settings.poster == .sheets {
                Stepper(value: $model.settings.posterSheets, in: 1...10) {
                    Text("Largeur : \(model.settings.posterSheets) feuille\(model.settings.posterSheets > 1 ? "s" : "")")
                }
            }
            if model.settings.poster != .off {
                if let placement = model.layout?.sides.first?.placements.first, let tile = placement.tile,
                   let renderer = model.thumbnailRenderer {
                    PosterMap(placement: placement, tile: tile, renderer: renderer, documentID: model.documentID)
                }
                HStack {
                    Text("Collage")
                    Slider(value: $model.settings.posterOverlapMM, in: 0...25).accessibilityLabel("Bande de collage")
                    Text("\(Int(model.settings.posterOverlapMM.rounded())) mm").monospacedDigit().frame(width: 46, alignment: .trailing)
                }
                Text("Coupe les marges gauche et haute de chaque feuille, puis colle-la sur le pointillé de la précédente.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scaleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            tiles("Taille", $model.settings.scaleMode, [
                (.fit, "Ajuster", "arrow.up.left.and.arrow.down.right"), (.actual, "Réelle", "ruler"),
                (.custom, "Choisir", "percent")])
            if model.settings.scaleMode == .custom {
                HStack {
                    Slider(value: $model.settings.customPercent, in: 10...200)
                        .accessibilityLabel("Échelle")
                    Text("\(Int(model.settings.customPercent.rounded())) %").monospacedDigit().frame(width: 50, alignment: .trailing)
                }
            }
        }
    }

    private var marginSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Marges")
            HStack {
                Slider(value: $model.settings.marginMM, in: 0...40).accessibilityLabel("Marges")
                Text(model.settings.marginMM < 0.5 ? "Minimum" : "\(Int(model.settings.marginMM.rounded())) mm")
                    .monospacedDigit().frame(width: 66, alignment: .trailing)
            }
        }
    }

    private var pagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Pages à imprimer")
            TextField("Toutes, ou par exemple 1-3, 5", text: $model.settings.rangeText)
                .textFieldStyle(.roundedBorder)
            if !model.rangeIsValid {
                Text("Indique des pages entre 1 et \(model.pageCount).").font(.callout).foregroundStyle(.red)
            }
            Picker("", selection: $model.settings.subset) {
                Text("Toutes").tag(PageSubset.all)
                Text("Impaires").tag(PageSubset.odd)
                Text("Paires").tag(PageSubset.even)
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
                Text("Simuler sans papier")
            }
            .help("Crée un PDF des feuilles au lieu de les envoyer à l'imprimante")
            Button { model.print() } label: {
                Label(model.simulate ? "Simuler l'impression" : "Imprimer",
                      systemImage: model.simulate ? "doc.text.magnifyingglass" : "printer").frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(!model.canPrint)
        }
        .padding(18)
    }

    private var summary: String {
        guard let l = model.layout else { return "Aucun document ouvert" }
        let sheets = l.sheetCount * model.settings.copies
        var parts = ["\(sheets) feuille\(sheets > 1 ? "s" : "")", l.landscape ? "paysage" : "portrait"]
        if let scale = l.sides.first?.placements.first?.scale { parts.append("échelle \(Int((scale * 100).rounded())) %") }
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
                    .accessibilityLabel("\(title) : \(option.1)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}
