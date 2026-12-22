import Foundation

/// Tiny two-language layer for the panel / menu bar copy.
/// Order of preference: `--lang en|zh` > `DOWNLOADFLOW_LANG` env > system preferred language.
enum L10n {
    static let isEnglish: Bool = {
        if let forced = launchConfig.lang ?? ProcessInfo.processInfo.environment["DOWNLOADFLOW_LANG"],
           !forced.isEmpty {
            return forced.lowercased().hasPrefix("en")
        }
        let preferred = Locale.preferredLanguages.first ?? "en"
        return preferred.lowercased().hasPrefix("en")
    }()

    static func t(_ zh: String, _ en: String) -> String { isEnglish ? en : zh }
}
