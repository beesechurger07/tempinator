import Foundation

enum L {
    static let isGerman: Bool = Locale.preferredLanguages.first?.hasPrefix("de") == true

    static func t(_ en: String, _ de: String) -> String {
        isGerman ? de : en
    }
}
