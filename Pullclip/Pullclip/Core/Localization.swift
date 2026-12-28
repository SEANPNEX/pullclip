import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case en
    case zhHans = "zh-Hans"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Follow System / 跟随系统"
        case .en: return "English"
        case .zhHans: return "简体中文"
        }
    }
}

@Observable
final class LocalizationStore {
    static let shared = LocalizationStore()

    var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "pullclip.language")
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "pullclip.language") ?? "system"
        self.language = AppLanguage(rawValue: saved) ?? .system
    }

    var isChinese: Bool {
        switch language {
        case .zhHans: return true
        case .en: return false
        case .system:
            return Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
        }
    }

    func t(_ en: String, _ zh: String) -> String {
        isChinese ? zh : en
    }
}
