import Foundation

/// Langue de l'interface : celle choisie par macOS pour l'application, parmi celles déclarées dans Info.plist.
/// Pour en changer sans toucher au Mac : Réglages Système > Général > Langue et région > Applications.
enum Language: String, CaseIterable {
    case french = "fr", english = "en"

    /// Pour les tests.
    nonisolated(unsafe) static var override: Language?
    private static let system = Bundle.main.preferredLocalizations.first.map { $0.hasPrefix("fr") ? Language.french : .english } ?? .english
    static var current: Language { override ?? system }

    /// Formats de date et de nombre : ceux de la région du Mac si elle est dans la même langue.
    static var locale: Locale {
        let mac = Locale.current
        if override == nil, mac.language.languageCode?.identifier == current.rawValue { return mac }
        return Locale(identifier: current == .french ? "fr_FR" : "en_US")
    }
}

/// Texte de l'interface dans la langue courante. Les deux versions restent côte à côte : impossible d'en oublier une.
func L(_ french: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    Language.current == .french ? french() : english()
}
