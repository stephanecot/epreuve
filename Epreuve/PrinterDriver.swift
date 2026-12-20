import Foundation

/// Réglage proposé par le pilote, avec ses propres choix.
struct DriverOption: Equatable {
    struct Choice: Equatable, Identifiable { var id: String, label: String }
    var keyword: String
    var title: String
    var choices: [Choice]
    var defaultChoice: String
}

/// Capacités lues dans la description de l'imprimante (PPD), quelle que soit la marque.
struct PrinterDriver: Equatable {
    var model = ""
    var quality: DriverOption?
    var grayChoice: String?             // valeur « gris » de ColorModel, si elle existe
    var supportsDuplex = false
    var supportsColor = true
    var reversesOutput = false          // imprime la dernière page en premier
    var defaultPageSize: String?

    init(ppd: String) {
        var options: [String: (title: String, choices: [DriverOption.Choice])] = [:], order: [String] = []
        var defaults: [String: String] = [:], french: [String: String] = [:]
        var current: String?, name = ""
        ppd.enumerateLines { line, _ in
            guard line.hasPrefix("*"), !line.hasPrefix("*%"), let colon = line.firstIndex(of: ":") else { return }
            let head = line[line.index(after: line.startIndex)..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let words = head.split(separator: " ", maxSplits: 1).map(String.init)
            guard let keyword = words.first else { return }
            let parts = words.count > 1 ? words[1].split(separator: "/", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces) } : []

            if keyword == "OpenUI" || keyword == "JCLOpenUI", let raw = parts.first {
                let key = raw.hasPrefix("*") ? String(raw.dropFirst()) : raw
                current = key
                if options[key] == nil { options[key] = (parts.count > 1 ? parts[1] : key, []); order.append(key) }
            } else if keyword == "CloseUI" || keyword == "JCLCloseUI" {
                current = nil
            } else if keyword == "NickName" || (keyword == "ModelName" && name.isEmpty) {
                name = value
            } else if keyword.hasPrefix("Default") {
                defaults[String(keyword.dropFirst(7))] = value
            } else if keyword.hasPrefix("fr."), let id = parts.first, parts.count > 1 {
                french[keyword.dropFirst(3) + " " + id] = parts[1]
            } else if keyword == current, let id = parts.first {
                options[keyword]?.choices.append(.init(id: id, label: parts.count > 1 && !parts[1].isEmpty ? parts[1] : id))
            }
        }

        model = name
        supportsColor = defaults["ColorDevice"] != "False" && !ppd.contains(/\*ColorDevice:\s*False/)
        reversesOutput = defaults["OutputOrder"] == "Reverse"
        defaultPageSize = defaults["PageSize"]
        // Chaque marque a son mot-clé (Duplex, EFDuplex, KD03Duplex, JCLDuplex…).
        supportsDuplex = order.contains { name in
            name.localizedCaseInsensitiveContains("duplex")
                && options[name]!.choices.contains { $0.id.localizedCaseInsensitiveContains("tumble") }
        }
        grayChoice = ["Gray", "Grayscale", "KGray", "Black", "Mono"].first { id in
            options["ColorModel"]?.choices.contains { $0.id == id } == true
        }

        func text(_ name: String) -> String { name + " " + options[name]!.title }
        let usable = order.filter { options[$0]!.choices.count > 1 }
        let pick = usable.first { $0 == "cupsPrintQuality" }
            ?? usable.first { text($0).contains(/(?i)quality|qualit|_qual/) }
            ?? usable.first { ["OutputMode", "PrintoutMode"].contains($0) }
            ?? usable.first { $0 == "Resolution" }
        if let pick {
            let choices = options[pick]!.choices.map {
                DriverOption.Choice(id: $0.id, label: Self.known[$0.id] ?? (Language.current == .french ? french[pick + " " + $0.id] : nil) ?? $0.label)
            }
            quality = DriverOption(keyword: pick, title: pick == "Resolution" ? L("Résolution", "Resolution") : L("Qualité", "Quality"), choices: choices,
                                   defaultChoice: choices.first { $0.id == defaults[pick] }?.id ?? choices[0].id)
        }
    }

    private static var known: [String: String] {
        ["Draft": L("Brouillon", "Draft"), "FastDraft": L("Brouillon rapide", "Fast draft"), "Normal": L("Normale", "Normal"),
         "High": L("Haute", "High"), "Best": L("Meilleure", "Best"), "Photo": "Photo", "Auto": L("Automatique", "Automatic")]
    }
}

/// Trajet du papier, mesuré avec une page de réglage : il dépend de l'imprimante et aucun pilote ne l'indique.
struct PaperPath: Codable, Equatable {
    enum Tray: String, Codable { case upright, drawer }
    var tray = Tray.upright
    var printsOnVisibleSide = true      // imprime la face qu'on voit quand la feuille est dans le bac
    var topEntersFirst = true           // le haut de la page est au bord repéré (bas du bac vertical, fond du tiroir)
    var outputFaceUp = true             // la feuille sort face imprimée visible
    var picksFromBack = false           // prend la feuille la plus éloignée de soi

    /// Modèles dont le trajet est connu ; les autres passent par la page de réglage.
    static func known(model: String) -> PaperPath? { model.contains("Smart Tank 5") ? smartTank : nil }
    /// Constaté sur papier : la feuille reprise en premier est celle du fond de la pile.
    static let smartTank = PaperPath(picksFromBack: true)
}
