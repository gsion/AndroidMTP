import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case zh
    case en

    var id: String { rawValue }
}

final class LocalizationCenter: ObservableObject, @unchecked Sendable {
    static let shared = LocalizationCenter()

    @Published private(set) var language: AppLanguage
    private let userDefaultsKey = "net.gsion.mtp.language"

    private init() {
        if let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
           let lang = AppLanguage(rawValue: raw) {
            language = lang
        } else {
            language = .zh
        }
    }

    func setLanguage(_ language: AppLanguage) {
        guard self.language != language else { return }
        self.language = language
        UserDefaults.standard.set(language.rawValue, forKey: userDefaultsKey)
    }

    func text(_ zh: String, _ en: String) -> String {
        language == .zh ? zh : en
    }
}
