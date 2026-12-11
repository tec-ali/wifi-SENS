import Foundation

/// Language selectable inside the app (independent of the iOS system language).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, de
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L("System")
        case .en: return "English"
        case .de: return "Deutsch"
        }
    }
}

enum Lang {
    static let storageKey = "app.language"

    /// Read on every call so a change in Settings applies immediately.
    static var isGerman: Bool {
        switch UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue {
        case AppLanguage.de.rawValue: return true
        case AppLanguage.en.rawValue: return false
        default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("de")
        }
    }

    /// Language code that is also sent to the sensors (for push messages).
    static var code: String { isGerman ? "de" : "en" }
    static var locale: Locale { Locale(identifier: isGerman ? "de_DE" : "en_US") }
}

/// Translates an English UI text into the selected language.
func L(_ en: String) -> String {
    guard Lang.isGerman else { return en }
    return German.table[en] ?? en
}

/// Translates a format string (placeholders: %@) and fills in the arguments.
func L(_ en: String, _ args: CVarArg...) -> String {
    String(format: L(en), locale: Lang.locale, arguments: args)
}
