import Foundation

/// The interface language. The app shows one language at a time: Chinese only, or English only.
public enum UILanguage: String, CaseIterable, Identifiable, Sendable {
    case system, chinese, english
    public var id: Self { self }

    /// UserDefaults key holding the reader's choice.
    public static let storageKey = "app.language"

    public static var current: UILanguage {
        UILanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system
    }

    /// Whether the interface is shown in English, resolving "follow system" from the device's preferred languages.
    public static var isEnglish: Bool {
        switch current {
        case .chinese: false
        case .english: true
        case .system: !(Locale.preferredLanguages.first ?? "zh").hasPrefix("zh")
        }
    }
}

/// Picks the Chinese or English form of an interface string for the current language.
public func L(_ chinese: String, _ english: String) -> String {
    UILanguage.isEnglish ? english : chinese
}
