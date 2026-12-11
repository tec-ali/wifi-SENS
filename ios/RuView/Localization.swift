import Foundation

/// Language selectable inside the app (independent of the iOS system language).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, de
    var id: String { rawValue }

    /// Shown in the language's own name so everyone finds theirs.
    var title: String {
        switch self {
        case .system: return L("System")
        case .en: return "English"
        case .de: return "Deutsch"
        }
    }

    var flag: String {
        switch self {
        case .system: return "⚙️"
        case .en: return "🇬🇧"
        case .de: return "🇩🇪"
        }
    }
}

enum Lang {
    static let storageKey = "app.language"
    static let supported = ["en", "de"]

    /// Resolved language code; read on every call so a change in Settings applies immediately.
    static var code: String {
        let pref = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        if pref != AppLanguage.system.rawValue, supported.contains(pref) { return pref }
        for l in Locale.preferredLanguages {
            let c = String(l.prefix(2))
            if supported.contains(c) { return c }
        }
        return "en"
    }

    static var isGerman: Bool { code == "de" }

    /// Language for texts the sensor sends itself.
    static var sensorCode: String { code }

    static var locale: Locale { Locale(identifier: code) }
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
