import Foundation

/// The interface language the user picked in Settings.
enum UILanguage: String, CaseIterable, Identifiable {
    case system, uk, en

    static let defaultsKey = "uiLanguage"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return tr("Як у системі", "Same as system")
        case .uk: return "Українська"
        case .en: return "English"
        }
    }

    /// The language the app actually speaks: "system" follows the Mac's first preferred
    /// language when it is Ukrainian, and English otherwise.
    var resolved: Lang {
        switch self {
        case .uk: return .uk
        case .en: return .en
        case .system:
            let first = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return first.hasPrefix("uk") ? .uk : .en
        }
    }

    static var stored: UILanguage {
        UILanguage(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .system
    }
}

enum Lang {
    case uk, en

    /// Read on every string lookup; AppState updates it when the setting changes.
    static var current: Lang = UILanguage.stored.resolved

    var locale: Locale { Locale(identifier: self == .uk ? "uk_UA" : "en_US") }
}

/// The interface string in the current language: Ukrainian first, English second.
func tr(_ uk: String, _ en: String) -> String {
    Lang.current == .en ? en : uk
}
