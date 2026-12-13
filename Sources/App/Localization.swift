import Foundation
import Observation

/// Which language the interface uses.
///
/// `system` follows the Mac's preferred-language list, so a Chinese Mac starts in
/// Chinese without anyone touching a setting. The explicit cases pin the choice.
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
	case system
	case english
	case chinese

	var id: String { rawValue }

	/// The name shown in the picker. Each language names itself, so the choice is
	/// readable even before the interface has switched.
	var title: String {
		switch self {
		case .system: return tr("Follow System", "跟随系统")
		case .english: return "English"
		case .chinese: return "简体中文"
		}
	}
}

/// The selected interface language, persisted and observed.
///
/// `@Observable` so SwiftUI redraws every view that calls `tr(_:_:)` the instant the
/// choice changes: the translation function reads `language`, and a read during a view's
/// body registers the dependency. Nothing has to be relaunched.
@Observable
final class Localization: @unchecked Sendable {

	static let shared = Localization()

	private enum Key {
		static let language = "appLanguage"
	}

	private let defaults: UserDefaults

	var language: AppLanguage {
		didSet {
			guard language != oldValue else { return }
			defaults.set(language.rawValue, forKey: Key.language)
		}
	}

	/// The language actually in effect, with `system` resolved against the Mac's list.
	var resolved: AppLanguage {
		switch language {
		case .english, .chinese:
			return language
		case .system:
			let preferred = Locale.preferredLanguages.first ?? "en"
			return preferred.hasPrefix("zh") ? .chinese : .english
		}
	}

	var isChinese: Bool { resolved == .chinese }

	private convenience init() {
		self.init(defaults: .standard)
	}

	init(defaults: UserDefaults) {
		self.defaults = defaults
		language =
			defaults.string(forKey: Key.language)
			.flatMap(AppLanguage.init(rawValue:)) ?? .system
	}

	/// English and Chinese kept side by side at the call site, so each string is written
	/// and reviewed in context rather than looked up by an opaque key.
	func string(_ english: String, _ chinese: String) -> String {
		resolved == .chinese ? chinese : english
	}
}

/// Translates a user-facing string. The Chinese half is ignored in English mode (and
/// pre-built interpolation in either half is harmless), so interpolated strings work too:
/// `tr("\(name) is locked", "\(name) 已锁定")`.
func tr(_ english: String, _ chinese: String) -> String {
	Localization.shared.string(english, chinese)
}