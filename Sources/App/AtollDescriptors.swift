import Foundation

/// What Gaze sends Atoll, as the JSON its server reads.
///
/// The shapes are AtollExtensionKit's Codable models as Swift writes them: an enum case is a
/// single-key object, an unlabelled value is "_0", and a size is `[width, height]`. Written by
/// hand rather than linking the kit (the build has no package manager), and kept free of app
/// state so a check can decode every descriptor with the kit's own models.
///
/// Only words and symbols go out: never a name, a face, a score or a password.
enum AtollDescriptor {

	/// The colours Gaze speaks in, as Atoll's colour descriptor.
	enum Tint {
		case accent, blue, green, orange, red, yellow, grey

		var json: [String: Double] {
			let rgb: (Double, Double, Double) = switch self {
			case .accent: (-1, -1, -1) // Atoll's "use the accent colour"
			case .blue: (0.04, 0.52, 1)
			case .green: (0.2, 0.78, 0.35)
			case .orange: (1, 0.58, 0)
			case .red: (1, 0.23, 0.19)
			case .yellow: (1, 0.8, 0)
			case .grey: (0.6, 0.6, 0.62)
			}
			return ["red": rgb.0, "green": rgb.1, "blue": rgb.2, "alpha": 1]
		}
	}

	/// One thing Gaze has to say: a symbol, its colour and a few words.
	struct Line: Equatable {
		let symbol: String
		let tint: Tint
		let words: String
	}

	// MARK: - What each moment says

	static var looking: Line { Line(symbol: "faceid", tint: .accent, words: tr("Looking for you", "正在寻找你")) }
	static var ready: Line { Line(symbol: "faceid", tint: .accent, words: tr("Gaze is ready", "Gaze 已就绪")) }
	static var unlocking: Line { Line(symbol: "checkmark.circle.fill", tint: .green, words: tr("Unlocking", "正在解锁")) }
	static var unlocked: Line { Line(symbol: "checkmark.circle.fill", tint: .green, words: tr("Unlocked", "已解锁")) }
	static var notRecognised: Line { Line(symbol: "xmark.circle.fill", tint: .orange,
		words: tr("Not recognised. Try again or use your password", "未能识别。请重试或输入密码")) }
	static var rejected: Line { Line(symbol: "xmark.circle.fill", tint: .red,
		words: tr("Face rejected. Use your password", "面容被拒绝。请输入密码")) }

	/// A movement Gaze asked for, with the arrow or feature it means.
	static func movement(_ name: String?) -> Line {
		switch name {
		case "nod": Line(symbol: "arrow.up.and.down", tint: .blue, words: tr("Nod", "点头"))
		case "turnLeft": Line(symbol: "arrow.left", tint: .blue, words: tr("Turn left", "向左转"))
		case "turnRight": Line(symbol: "arrow.right", tint: .blue, words: tr("Turn right", "向右转"))
		case "blink": Line(symbol: "eye", tint: .blue, words: tr("Blink", "眨眼"))
		case "openMouth": Line(symbol: "mouth", tint: .blue, words: tr("Open your mouth", "张开嘴"))
		case "followLight": Line(symbol: "light.max", tint: .blue, words: tr("Follow the light", "跟随光点"))
		default: Line(symbol: "faceid", tint: .blue, words: tr("Move your head", "转动头部"))
		}
	}

	/// Why Gaze can't check right now, from the status feed's reason, with what to do instead.
	static func unavailable(_ reason: String?) -> Line {
		let words = switch reason {
		case "paused": tr("Gaze is paused. Use your password", "Gaze 已暂停。请输入密码")
		case "lockedOut": tr("Too many tries. Use your password", "尝试次数过多。请输入密码")
		case "passwordChanged": tr("Your password changed. Use it once to unlock", "密码已更改。请用它解锁一次")
		case "cameraNotResponding": tr("The camera isn’t responding. Use your password", "相机没有响应。请输入密码")
		case "recognitionUnavailable": tr("Gaze can’t check faces now. Use your password", "Gaze 现在无法检查面容。请输入密码")
		case "passwordEntryFailed": tr("Couldn’t type your password. Use it to unlock", "无法输入密码。请手动输入")
		default: tr("Gaze can’t check now. Use your password", "Gaze 现在无法检查。请输入密码")
		}
		let symbol = reason == "paused" ? "pause.circle.fill" : "exclamationmark.triangle.fill"
		return Line(symbol: symbol, tint: reason == "paused" ? .grey : .yellow, words: words)
	}

	// MARK: - Building blocks

	static func icon(_ name: String, size: Double = 16, weight: String = "regular") -> [String: Any] {
		["symbol": ["name": name, "size": size, "weight": weight] as [String: Any]]
	}

	static func font(_ size: Double, _ weight: String = "regular", digits: Bool = false) -> [String: Any] {
		["size": size, "weight": weight, "design": "default", "isMonospacedDigit": digits]
	}

	static func text(_ words: String, _ font: [String: Any], _ tint: Tint? = nil) -> [String: Any] {
		var body: [String: Any] = ["_0": words, "font": font, "alignment": "leading"]
		if let tint { body["color"] = tint.json }
		return ["text": body]
	}

	static func symbol(_ name: String, _ tint: Tint) -> [String: Any] {
		["icon": ["_0": icon(name, size: 15, weight: "semibold"), "tint": tint.json] as [String: Any]]
	}

	// MARK: - Live activity

	/// A line in Atoll's notch while Gaze scans, and the result after.
	static func liveActivity(id: String, bundleIdentifier: String, line: Line, title: String = "Gaze",
		result: Bool = false, priority: String = "normal", peek: Bool = true) -> [String: Any] {
		var trailing: [String: Any] = ["none": [String: Any]()]
		// A result keeps the face mark in front and puts its tick or cross at the end, so the
		// activity still reads as Gaze's at a glance.
		if result { trailing = ["icon": ["_0": icon(line.symbol)]] }
		let leading = result ? icon("faceid") : icon(line.symbol)
		return [
			"id": id,
			"bundleIdentifier": bundleIdentifier,
			"priority": priority,
			"title": title,
			"subtitle": line.words,
			"leadingIcon": leading,
			"trailingContent": trailing,
			"progress": 0,
			"accentColor": line.tint.json,
			"allowsMusicCoexistence": true,
			"metadata": [String: String](),
			"centerTextStyle": "inheritUser",
			"sneakPeekConfig": ["enabled": true, "duration": 2.0, "style": "standard", "showOnUpdate": peek] as [String: Any],
		]
	}

	// MARK: - Lock screen widget

	/// One line under the clock on the lock screen: what Gaze is doing, or what to do instead.
	/// Gone the moment the Mac unlocks.
	static func lockScreenWidget(id: String, bundleIdentifier: String, line: Line) -> [String: Any] {
		[
			"id": id,
			"bundleIdentifier": bundleIdentifier,
			"layoutStyle": "inline",
			"position": ["alignment": "center", "verticalOffset": 0, "horizontalOffset": 0, "clampMode": "safeRegion"] as [String: Any],
			"size": [340, 48],
			"material": "liquid",
			"cornerRadius": 24,
			"content": [symbol(line.symbol, line.tint), text(line.words, font(14, "medium"))],
			"accentColor": line.tint.json,
			"dismissOnUnlock": true,
			"priority": "normal",
			"metadata": [String: String](),
		]
	}

	// MARK: - Notch tab

	/// Gaze's week so far, for the tab. Counts only.
	struct Week: Equatable {
		var unlocks: Int
		var attempts: Int
		/// Median seconds to unlock, when Gaze unlocked at all.
		var typical: Double?
	}

	/// A Gaze tab in Atoll's open notch: whether Gaze is on, and how this week went.
	static func notchTab(id: String, bundleIdentifier: String, status: Line, detail: String, week: Week) -> [String: Any] {
		var weekLines: [[String: Any]] = []
		if week.attempts == 0 {
			weekLines.append(text(tr("No unlocks yet this week", "本周还没有解锁"), font(13), .grey))
		} else {
			let unlocks = week.unlocks == 1 ? tr("1 unlock by Gaze", "Gaze 解锁 1 次")
				: tr("\(week.unlocks) unlocks by Gaze", "Gaze 解锁 \(week.unlocks) 次")
			weekLines.append(text(unlocks, font(15, "semibold", digits: true)))
			let percent = Int((Double(week.unlocks) * 100 / Double(week.attempts)).rounded())
			var line = tr("\(percent)% of \(week.attempts) tries", "\(week.attempts) 次尝试中占 \(percent)%")
			if let typical = week.typical {
				line += tr(" · typically \(String(format: "%.1f", typical)) s", " · 通常 \(String(format: "%.1f", typical)) 秒")
			}
			weekLines.append(text(line, font(12, digits: true), .grey))
		}
		let tab: [String: Any] = [
			"title": "Gaze",
			"iconSymbolName": "faceid",
			"preferredHeight": 170,
			"sections": [
				[
					"id": "status",
					"layout": "stack",
					"elements": [symbol(status.symbol, status.tint), text(status.words, font(15, "semibold")), text(detail, font(12), .grey)],
				] as [String: Any],
				[
					"id": "week",
					"title": tr("This week", "本周"),
					"layout": "stack",
					"elements": weekLines,
				] as [String: Any],
			],
			"allowWebInteraction": false,
		]
		return [
			"id": id,
			"bundleIdentifier": bundleIdentifier,
			"priority": "low",
			"accentColor": Tint.accent.json,
			"metadata": [String: String](),
			"tab": tab,
		]
	}
}
