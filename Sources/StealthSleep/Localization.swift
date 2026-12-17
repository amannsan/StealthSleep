import Foundation

/// Lightweight Japanese / English localization helper based on the user's macOS preferred language.
enum L10n {
    static let isJapanese: Bool = {
        Locale.preferredLanguages.first?.hasPrefix("ja") == true
    }()

    static func text(en: String, ja: String) -> String {
        isJapanese ? ja : en
    }
}
