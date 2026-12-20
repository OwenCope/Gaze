import AppKit
import Observation
import SwiftUI

/// General › Developer, there while Developer mode is on: which Mac the pictures show and in
/// which colour, a guide to paste into an AI agent, and what Gaze did lately. Test Recognition
/// isn't here: it has its place on the Unlock page and in the menu bar.
///
/// Nothing here can unlock, start a scan on its own, or change a security setting. The
/// picture choice is the one the Gaze Device Preview tool writes, and changes pictures only.
struct DeveloperPage: View {
	@State private var events = DeveloperEvents.shared
	@State private var preview = DevicePreview.shared
	@State private var copied = false
	@State private var copiedReset: Task<Void, Never>?

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			SettingsSection(
				title: tr("Pictures", "图片"),
				footer: tr(
					"Only the pictures change: About, Appearance and the walkthrough. Unlocking and the panel under the notch use this Mac as it is.",
					"只有图片会改变：关于、外观和引导中的图片。解锁和刘海下方的面板仍按这台 Mac 的实际情况工作。")
			) {
				SettingRow(title: tr("Show pictures as", "图片显示为"), symbol: "laptopcomputer") {
					SettingsChoiceMenu(title: tr("Show pictures as", "图片显示为"), values: PictureMac.all, selection: macChoice) { $0.title }
				}
				let finishes = PictureMac.finishes(for: preview.model)
				if let chosen = PictureMac.finish(of: preview.model) {
					RowDivider()
					SettingRow(title: tr("Colour", "颜色"), detail: chosen.title, symbol: "paintpalette") {
						MacFinishSwitcher(finishes: finishes, selection: finishChoice)
					}
					.transition(.opacity)
				}
				RowDivider()
				SettingRow(
					title: tr("Screen", "屏幕"),
					detail: tr("Automatic follows the screen Settings is on", "“自动”会跟随设置窗口所在的屏幕"),
					symbol: "display"
				) {
					SettingsChoiceMenu(title: tr("Screen", "屏幕"), values: PictureMac.screens, selection: screenChoice) {
						PictureMac.title(for: $0)
					}
				}
			}
			.animation(.smooth(duration: 0.3), value: PictureMac.finishes(for: preview.model).isEmpty)

			SettingsSection(
				title: tr("AI agents", "AI 智能体"),
				footer: tr(
					"The guide tells an agent to leave security settings, faces and your password alone.",
					"指南会告诉智能体不要改动安全设置、面容和你的密码。")
			) {
				SettingRow(
					title: tr("Agent guide", "智能体指南"),
					detail: tr(
						"How to open any page, read settings and follow what Gaze is doing. Paste it into Claude Code, Codex or any agent.",
						"如何打开任意页面、读取设置并跟踪 Gaze 正在做什么。把它粘贴给 Claude Code、Codex 或任何智能体。"),
					symbol: "doc.on.clipboard"
				) {
					Button(action: copyGuide) {
						HStack(spacing: 5) {
							if copied {
								Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).transition(.scale.combined(with: .opacity))
							}
							Text(copied ? tr("Copied", "已复制") : tr("Copy", "复制"))
								.contentTransition(.interpolate)
						}
					}
					.gazeButton()
					.fixedSize()
				}
			}

			SettingsSection(title: tr("Recent events", "最近的事件")) {
				if events.entries.isEmpty {
					SettingRow(
						title: tr("Nothing yet", "暂无事件"),
						detail: tr(
							"Lock your Mac or open a locked app, and what Gaze does shows here.",
							"锁定 Mac 或打开一个已锁定的应用，Gaze 的动作就会显示在这里。"),
						symbol: "list.bullet"
					) { EmptyView() }
				} else {
					ForEach(Array(events.entries.enumerated()), id: \.element.id) { index, entry in
						if index > 0 { RowDivider().padding(.leading, DeveloperEventRow.symbolColumn + 10) }
						DeveloperEventRow(entry: entry)
					}
					RowDivider()
					SettingRow(title: tr("Kept until Gaze quits, never saved", "保留到 Gaze 退出，从不保存")) {
						Button(tr("Clear", "清除")) { withAnimation(.smooth(duration: 0.25)) { events.clear() } }
							.gazeButton()
							.fixedSize()
					}
				}
			}
			.animation(.smooth(duration: 0.3), value: events.entries)
		}
	}

	private var macChoice: Binding<PictureMac> {
		Binding(get: { PictureMac.matching(preview.model) }, set: { PictureMac.write(DevicePreview.modelKey, $0.key) })
	}

	/// The colour of the Mac chosen above; the size it was saved with stays.
	private var finishChoice: Binding<PictureMac.Finish> {
		Binding(
			get: { PictureMac.finish(of: preview.model) ?? PictureMac.Finish.silver },
			set: { finish in
				guard let kind = preview.model?.split(separator: ":").first else { return }
				PictureMac.write(DevicePreview.modelKey, "\(kind):\(finish.key)")
			})
	}

	private var screenChoice: Binding<DevicePreview.Screen> {
		Binding(get: { preview.screen }, set: { PictureMac.write(DevicePreview.screenKey, $0 == .auto ? nil : $0.rawValue) })
	}

	private func copyGuide() {
		NSPasteboard.general.clearContents()
		NSPasteboard.general.setString(AgentGuide.text(), forType: .string)
		withAnimation(.smooth(duration: 0.25)) { copied = true }
		copiedReset?.cancel()
		copiedReset = Task {
			try? await Task.sleep(for: .seconds(1.6))
			guard !Task.isCancelled else { return }
			withAnimation(.smooth(duration: 0.25)) { copied = false }
		}
	}
}

/// One event: its symbol in a column of its own, so every name starts at the same place, and
/// the time it happened. Tighter than a settings row: it's a log, read down the list.
struct DeveloperEventRow: View {
	let entry: DeveloperEvents.Entry

	static let symbolColumn: CGFloat = 20

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: entry.symbol)
				.font(.system(size: 13, weight: .medium))
				.foregroundStyle(entry.tint ?? Theme.secondaryLabel)
				.frame(width: Self.symbolColumn)
				.accessibilityHidden(true)
			Text(entry.title)
				.font(Typography.row)
				.foregroundStyle(Theme.label)
				.lineLimit(1)
			Spacer(minLength: 8)
			Text(entry.date, format: .dateTime.hour().minute().second())
				.font(Typography.detail.monospacedDigit())
				.foregroundStyle(Theme.secondaryLabel)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 8)
		.frame(minHeight: 36)
		.accessibilityElement(children: .combine)
	}
}

/// A Mac the pictures can show, by the name the Gaze Device Preview tool writes.
struct PictureMac: Hashable {
	/// nil is this Mac.
	let key: String?
	let title: String

	static let thisMac = PictureMac(key: nil, title: tr("This Mac", "这台 Mac"))
	static let all: [PictureMac] = [
		thisMac,
		PictureMac(key: "air", title: "MacBook Air"),
		PictureMac(key: "air-2020", title: "MacBook Air (M1)"),
		PictureMac(key: "pro", title: "MacBook Pro"),
		PictureMac(key: "proled", title: "MacBook Pro PROLED"),
		PictureMac(key: "pro-13", title: "MacBook Pro 13\""),
		PictureMac(key: "neo", title: "MacBook Neo"),
	]
	static let screens: [DevicePreview.Screen] = [.auto, .builtIn, .external]

	static func title(for screen: DevicePreview.Screen) -> String {
		switch screen {
		case .auto: tr("Automatic", "自动")
		case .builtIn: tr("This Mac’s screen", "这台 Mac 的屏幕")
		case .external: tr("A second display", "外接显示器")
		}
	}

	/// A colour a Mac comes in, as Apple names it and the Device Preview tool writes it.
	struct Finish: Hashable, Identifiable {
		let key: String
		let title: String
		let colour: Color
		var id: String { key }

		static let midnight = Finish(key: "midnight", title: tr("Midnight", "午夜色"), colour: Color(red: 0.18, green: 0.21, blue: 0.26))
		static let silver = Finish(key: "silver", title: tr("Silver", "银色"), colour: Color(red: 0.89, green: 0.89, blue: 0.9))
		static let starlight = Finish(key: "starlight", title: tr("Starlight", "星光色"), colour: Color(red: 0.94, green: 0.89, blue: 0.83))
		static let skyBlue = Finish(key: "sky-blue", title: tr("Sky Blue", "天蓝色"), colour: Color(red: 0.75, green: 0.83, blue: 0.9))
		static let spaceBlack = Finish(key: "space-black", title: tr("Space Black", "深空黑色"), colour: Color(red: 0.18, green: 0.18, blue: 0.19))
		static let blush = Finish(key: "blush", title: tr("Blush", "腮红色"), colour: Color(red: 0.95, green: 0.79, blue: 0.77))
		static let citrus = Finish(key: "citrus", title: tr("Citrus", "柑橘色"), colour: Color(red: 0.91, green: 0.89, blue: 0.48))
		static let indigo = Finish(key: "indigo", title: tr("Indigo", "靛蓝色"), colour: Color(red: 0.29, green: 0.31, blue: 0.56))
	}

	/// The colours the chosen Mac comes in, the one its pictures use when none is named first.
	/// None for This Mac (its own colour is read from it) or a Mac the pictures have in one.
	static func finishes(for model: String?) -> [Finish] {
		switch matching(model).key {
		case "air": [.midnight, .silver, .starlight, .skyBlue]
		case "pro", "proled": [.spaceBlack, .silver]
		case "neo": [.silver, .blush, .citrus, .indigo]
		default: []
		}
	}

	/// The colour the pictures show the chosen Mac in: the one saved, else its first.
	static func finish(of model: String?) -> Finish? {
		let finishes = finishes(for: model)
		let saved = model?.split(separator: ":").dropFirst().first.map(String.init)
		return finishes.first { $0.key == saved } ?? finishes.first
	}

	/// The choice a saved name belongs to: "proled16:silver" is a PROLED.
	static func matching(_ model: String?) -> PictureMac {
		guard let model, let kind = model.split(separator: ":").first.map(String.init) else { return thisMac }
		let family = ["air15": "air", "pro16": "pro", "proled16": "proled"][kind] ?? kind
		return all.first { $0.key == family } ?? thisMac
	}

	/// Saves the choice where the tool keeps it, and redraws every picture.
	@MainActor static func write(_ key: String, _ value: String?) {
		if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
		DevicePreview.shared.read()
	}
}

/// The chosen Mac's colours as round swatches, the way Appearance shows Gaze's colours. A ring
/// marks the chosen one: a white dot would vanish on Silver and Starlight.
struct MacFinishSwitcher: View {
	let finishes: [PictureMac.Finish]
	@Binding var selection: PictureMac.Finish

	var body: some View {
		HStack(spacing: 9) {
			ForEach(finishes) { finish in
				let chosen = finish == selection
				Button { withAnimation(.smooth(duration: 0.2)) { selection = finish } } label: {
					Circle()
						.fill(finish.colour.gradient)
						.frame(width: 18, height: 18)
						.overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
						.overlay(
							Circle()
								.strokeBorder(Color.primary.opacity(chosen ? 0.4 : 0), lineWidth: 1.5)
								.padding(-3.5))
						.contentShape(Circle().inset(by: -4))
				}
				.buttonStyle(.plain)
				.help(finish.title)
				.accessibilityLabel(finish.title)
				.accessibilityAddTraits(chosen ? .isSelected : [])
			}
		}
		.padding(.horizontal, 4)
	}
}

/// What Gaze did lately, for General › Developer: the status feed's events and values, kept in
/// memory while Developer mode is on. Never written down and never posted anywhere.
@MainActor @Observable
final class DeveloperEvents {
	static let shared = DeveloperEvents()

	struct Entry: Identifiable, Equatable {
		let id = UUID()
		let date: Date
		let title: String
		let symbol: String
		var tint: Color?
	}

	private(set) var entries: [Entry] = []
	static let limit = 12

	func record(_ event: GazeStatusBroadcast.Event, _ info: [String: Any]) {
		guard Preferences.shared.developerMode, let entry = Self.entry(event, info) else { return }
		entries.insert(entry, at: 0)
		if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
	}

	func clear() { entries.removeAll() }

	static func entry(_ event: GazeStatusBroadcast.Event, _ info: [String: Any], at date: Date = Date()) -> Entry? {
		func make(_ title: String, _ symbol: String, _ tint: Color? = nil) -> Entry {
			Entry(date: date, title: title, symbol: symbol, tint: tint)
		}
		func appName() -> String {
			guard let id = info["bundleID"] as? String else { return tr("an app", "一个应用") }
			return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
				.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
		}
		switch event {
		case .hello, .state:
			return nil
		case .screenLocked:
			return make(tr("Screen locked", "屏幕已锁定"), "lock.fill")
		case .screenUnlocked:
			switch info["by"] as? String {
			case "gaze": return make(tr("Unlocked by Gaze", "由 Gaze 解锁"), "lock.open.fill", .green)
			case "other": return make(tr("Unlocked another way", "以其他方式解锁"), "lock.open.fill")
			default: return make(tr("Screen unlocked", "屏幕已解锁"), "lock.open.fill")
			}
		case .scanStarted:
			return make(tr("Scan started", "开始扫描"), "viewfinder")
		case .scanStopped:
			return make(tr("Scan stopped", "停止扫描"), "stop.circle")
		case .challenge:
			let movement = (info["movement"] as? String).flatMap(GazeStatusBroadcast.Movement.init(rawValue:))
			let title: String
			switch movement {
			case .nod: title = tr("Asked for a nod", "要求点头")
			case .turnLeft: title = tr("Asked to turn left", "要求向左转头")
			case .turnRight: title = tr("Asked to turn right", "要求向右转头")
			case .blink: title = tr("Asked for a blink", "要求眨眼")
			case .openMouth: title = tr("Asked to open your mouth", "要求张嘴")
			case .followLight: title = tr("Asked to follow the light", "要求跟随光点")
			case nil: title = tr("Asked for a movement", "要求做一个动作")
			}
			return make(title, "face.dashed")
		case .recognised:
			return make(tr("Recognised", "已认出"), "checkmark.circle.fill", .green)
		case .notRecognised:
			return make(tr("Not recognised", "未认出"), "xmark.circle.fill", .orange)
		case .spoofRejected:
			return make(tr("Turned away: not a real face", "已拒绝：不是真实面容"), "exclamationmark.shield.fill", .red)
		case .unavailable:
			let reason = (info["reason"] as? String).flatMap(GazeStatusBroadcast.Reason.init(rawValue:))
			let why: String
			switch reason {
			case .paused: why = tr("paused", "已暂停")
			case .lockedOut: why = tr("locked out", "已锁定")
			case .passwordChanged: why = tr("the password changed", "密码已更改")
			case .cameraNotResponding: why = tr("the camera didn’t respond", "相机没有响应")
			case .recognitionUnavailable: why = tr("recognition unavailable", "识别不可用")
			case .passwordEntryFailed: why = tr("the password couldn’t be entered", "无法输入密码")
			case .other, nil: why = tr("another reason", "其他原因")
			}
			return make(tr("Couldn’t scan: \(why)", "无法扫描：\(why)"), "exclamationmark.triangle.fill", .orange)
		case .appLockShown:
			return make(tr("Locked \(appName())", "已锁定 \(appName())"), "lock.app.dashed")
		case .appLockUnlocked:
			return make(tr("Opened \(appName())", "已打开 \(appName())"), "lock.open")
		}
	}
}

/// A short guide to Gaze for an AI agent, copied from General › Developer. Everything in it
/// works from outside the app already; it only writes down how, with this Mac's paths.
@MainActor
enum AgentGuide {
	static func text() -> String {
		let info = Bundle.main.infoDictionary
		let version = info?["CFBundleShortVersionString"] as? String ?? "?"
		let build = info?["CFBundleVersion"] as? String ?? "?"
		let executable = Bundle.main.executablePath ?? "/Applications/Gaze.app/Contents/MacOS/Gaze"
		let pages = SettingsPane.allCases.filter { $0 != .movements && $0 != .attempts }
			.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
		let events = GazeStatusBroadcast.Event.allCases.filter { $0 != .hello && $0 != .state }
			.map(\.rawValue).joined(separator: ", ")
		let status = GazeStatusBroadcast.prefix
		return """
			# Gaze, for agents

			Gaze \(version) (\(build)) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString). Gaze unlocks this Mac with its owner's face.

			## Open a Settings page

			    "\(executable)" --settings --settings-pane=<page>

			The Gaze that's running shows the page; no second copy starts.
			Pages: \(pages).

			## Read the settings

			    defaults read com.gazeunlock.Gaze

			## Follow what Gaze is doing

			With General › Share status with other apps on, Gaze posts distributed notifications named \(status)<event>: \(events). Post \(status)request and Gaze answers with \(status)state. They carry only what someone looking at the screen could see. Details: https://github.com/OwenCope/Gaze/blob/main/docs/status-notifications.md

			## Show the pictures as another Mac

			    defaults write com.gazeunlock.Gaze previewMacModel proled:silver
			    defaults delete com.gazeunlock.Gaze previewMacModel

			Models: air, air15, air-2020, pro, pro16, proled, proled16, pro-13, neo, each with an optional :colour. Post the distributed notification com.gazeunlock.Gaze.devicePreviewChanged after a change. Only pictures change.

			## Leave alone

			Don't change security, unlock or App Lock settings, faces or the stored password. Never try to unlock the Mac or get past a Gaze prompt. Ask the owner instead.
			"""
	}
}
