import Foundation
import CoreFoundation
import Security
import SwiftUI
import Observation

/// User-facing feature switches.
///
/// Anything that weakens security is off by default and anything that strengthens it is
/// opt-in only where it costs something — so the defaults are the ones a person would
/// pick if they never opened this screen.
///
/// Every setting is a *stored* property that persists on `didSet`, rather than a computed
/// wrapper around `UserDefaults`. That is not a style choice: `@Observable` only tracks
/// stored properties, so computed accessors change the value without ever telling SwiftUI,
/// and the UI silently stops reflecting reality — radio buttons that refuse to move,
/// toggles that snap back.
@Observable
@MainActor
final class Preferences {

	static let shared = Preferences()

	/// How the notch panel is drawn.
	enum NotchStyle: String, CaseIterable, Sendable {
		case normal
		case liquidGlass

		var title: String {
			switch self {
			case .normal: return tr("Solid", "实心")
			case .liquidGlass: return tr("Liquid Glass", "Liquid Glass")
			}
		}
	}

	/// Whether the panel hangs off the notch or detaches from it.
	///
	/// Nebulark's idea, and Owen's refinement of it: rather than the panel growing out of
	/// the housing, a separate rounded island pops out below it — the shape Apple Pay drops
	/// from the Dynamic Island. Kept as a setting rather than a replacement because the two
	/// read very differently and people wanted different things in the server.
	enum PanelShape: String, CaseIterable, Sendable {
		/// Grows out of the housing as a tab exactly as wide as it, nearly square, with round
		/// lower corners: Benteltje's shape.
		case notch
		/// Grows out of the housing, wider than it, square across the top, rounded below.
		case attached
		/// A separate rounded island, detached from the notch and floating under it.
		case island
		/// A floating capsule under the notch, like iPhone. Stored as "minimal" so
		/// existing saved preferences still decode.
		case dynamicIsland = "minimal"

		/// A matched pair, which "Attached" and "Island" were not: one described a
		/// relationship, the other described an object, so the two never read as two answers
		/// to the same question. Both of these say what the panel *does*.
		var title: String {
			switch self {
			case .notch: return tr("Notch", "刘海")
			case .attached: return tr("Wide notch", "宽刘海")
			case .island: return tr("Floating", "悬浮")
			case .dynamicIsland: return tr("Camera", "摄像头")
			}
		}

		var detail: String {
			switch self {
			case .notch:
				return tr("Grows down from the notch, as wide as it", "从刘海向下展开，与刘海同宽")
			case .attached:
				return tr("Hangs from the notch, wider than it, with the mark in the middle", "从刘海垂下，比刘海更宽，标记位于中间")
			case .island:
				return tr("Glass that floats just below the notch", "悬浮在刘海正下方的玻璃")
			case .dynamicIsland:
				return tr("Grows out of the camera, as Face ID does on iPhone", "从摄像头展开，就像 iPhone 上的面容 ID")
			}
		}
	}

	/// Where the Gaze mark appears while Gaze is running.
	///
	/// Ruken's suggestion, and Sapphire's behaviour: rather than a panel dropping out with a
	/// large mark in it, a small mark on the *ear* — the strip of screen beside the camera
	/// housing — so nothing ever covers the lock screen. The panel stays put and the menu bar
	/// band carries the whole thing.
	enum GlyphPlacement: String, CaseIterable, Sendable {
		/// A panel drops out of the notch with the mark in the middle of it.
		case centred
		/// The mark sits beside the cutout, opposite the padlock. Nothing drops.
		case ear = "corner"

		var title: String {
			switch self {
			case .centred: return tr("In the panel", "面板内")
			case .ear: return tr("On the ear", "耳朵旁")
			}
		}
	}

	/// How the app's own windows are drawn.
	enum AppTheme: String, CaseIterable, Sendable {
		/// Whatever the Mac is set to.
		case system
		case light
		case dark

		var title: String {
			switch self {
			case .system: return tr("Auto", "自动")
			case .light: return tr("Light", "浅色")
			case .dark: return tr("Dark", "深色")
			}
		}

		/// Nil means "do not force one", which is what following the system means.
		var colorScheme: ColorScheme? {
			switch self {
			case .light: return .light
			case .dark: return .dark
			case .system: return nil
			}
		}
	}

	/// The colour of the native unlock animation.
	///
	/// The two sets of clips that ship, and Gaze's own colour: the blue clips turned to the
	/// colour picked in Appearance (or the Mac's accent), so the panel matches the window and
	/// the wallpaper it was picked from.
	enum UnlockAnimationColour: String, CaseIterable, Sendable {
		case app
		case blue
		case green

		var title: String {
			switch self {
			case .app: return tr("Gaze's colour", "Gaze 的颜色")
			case .blue: return tr("Blue", "蓝色")
			case .green: return tr("Green", "绿色")
			}
		}

		/// The clips it plays: Gaze's colour starts from the blue ones.
		var clipName: String { self == .green ? "green" : "blue" }
	}

	/// Events that can start a face scan automatically.
	enum AutoScanTrigger: String, CaseIterable, Sendable {
		case wake
		case lock
		case space
		case hover

		var title: String {
			switch self {
			case .wake: return tr("On wake", "唤醒时")
			case .lock: return tr("On lock", "锁定时")
			case .space: return tr("On Space", "按空格键时")
			case .hover: return tr("On hover", "悬停时")
			}
		}

		var detail: String {
			switch self {
			case .wake: return tr("When the Mac or its display wakes to the lock screen, or the screen saver goes", "Mac 或显示器唤醒到锁定屏幕，或屏幕保护程序退出时")
			case .lock: return tr("When the screen locks while you’re using the Mac", "在你使用 Mac 时屏幕锁定时")
			case .space: return tr("When you press Space on the lock screen. Needs Input Monitoring", "在锁定屏幕上按空格键时。需要输入监控权限")
			case .hover: return tr("When the pointer moves onto the panel under the notch", "指针移到刘海下方的面板上时")
			}
		}
	}

	/// How many completed movement responses Mac unlock asks for.
	///
	/// Two is the default for new and existing users. One is quicker and two asks
	/// for another completed response. None skips the movement prompt and relies
	/// on face match plus the photo and screen checks.
	enum UnlockMovementCount: Int, CaseIterable, Sendable {
		case none = 0
		case one = 1
		case two = 2

		var title: String {
			switch self {
			case .none: return tr("No movement (less secure)", "不做动作（安全性较低）")
			case .one: return tr("One movement", "一个动作")
			case .two: return tr("Two movements (recommended)", "两个动作（推荐）")
			}
		}

		/// The name under each step of the Settings slider.
		var shortTitle: String {
			switch self {
			case .none: return tr("None", "无")
			case .one: return tr("One", "一")
			case .two: return tr("Two", "二")
			}
		}

		/// Missing or invalid stored values fall back to `.two`, so installations
		/// that predate this setting keep their current behaviour.
		static func resolve(stored: Any?) -> UnlockMovementCount {
			guard let number = stored as? NSNumber,
				CFGetTypeID(number) != CFBooleanGetTypeID(),
				let count = Int(exactly: number.doubleValue) else { return .two }
			return UnlockMovementCount(rawValue: count) ?? .two
		}
	}

	/// How strictly a face must match its enrolment to unlock.
	enum RecognitionSensitivity: String, CaseIterable, Sendable {
		case relaxed
		case standard
		case strict

		var title: String {
			switch self {
			case .relaxed: return tr("Relaxed", "宽松")
			case .standard: return tr("Standard (recommended)", "标准（推荐）")
			case .strict: return tr("Strict", "严格")
			}
		}

		/// The name under each step of the Settings slider.
		var shortTitle: String {
			switch self {
			case .relaxed: return tr("Relaxed", "宽松")
			case .standard: return tr("Standard", "标准")
			case .strict: return tr("Strict", "严格")
			}
		}

		/// Added to the embedder's match threshold. Relaxed helps in dim rooms;
		/// strict is harder to fool.
		var thresholdOffset: Float {
			switch self {
			case .relaxed: return -0.08
			case .standard: return 0
			case .strict: return 0.05
			}
		}
	}


	private enum Key {
		static let appTheme = "appTheme"
		static let appColour = "appColour"
		static let appColourStrength = "appColourStrength"
		static let concentricCorners = "concentricCorners"
		static let autofillEnabled = "autofillEnabled"
		static let invertPageSwipe = "invertPageSwipe"
		static let glyphPlacement = "notchGlyphPlacement"
		static let panelShape = "notchPanelShape"
		static let notchlessPanelShape = "notchlessPanelShape"
		static let displayPanelShapes = "displayPanelShapes"
		static let displayNames = "displayNames"
		static let notchStyle = "notchStyle"
		static let notchTransparency = "notchTransparency"
		static let notchTint = "notchTint"
		static let notchTintStrength = "notchTintStrength"
		static let notchBlackReach = "notchBlackReach"
		static let showNotchCaptions = "showNotchCaptions"
		static let notchHeightAdjust = "notchHeightAdjust"
		static let notchWidthAdjust = "notchWidthAdjust"
		static let broadcastStatus = "broadcastStatus"
		static let showInAtoll = "showInAtoll"
		static let atollActivities = "atollActivities"
		static let atollLockScreen = "atollLockScreen"
		static let atollNotchTab = "atollNotchTab"
		static let developerMode = "developerMode"
		static let touchIDFallback = "touchIDFallback"
		static let tamperProtection = "tamperProtection"
		static let requireBuiltInCamera = "requireBuiltInCamera"
		static let allowExternalCamera = "allowExternalCamera"
		static let approveAutoFillPrompts = "approveAutoFillPrompts"
		static let approveAdminPrompts = "approveAdminPrompts"
		static let unlockMovementCount = "unlockMovementCount"
		static let nativeUnlockAnimation = "nativeUnlockAnimation"
		static let unlockAnimationColour = "unlockAnimationColour"
		static let autoScanTriggers = "autoScanTriggers"
		static let lookMovement = "lookMovement"
		static let disabledMovements = "disabledMovements"
		static let recognitionSensitivity = "recognitionSensitivity"
		static let detectionDistance = "detectionDistance"
		static let showsMenuBarIcon = "showsMenuBarIcon"
		static let shareUsage = "shareUsage"
		static let unlockBackend = "unlockBackend"
		static let pausedUntil = "pausedUntil"
		static let walkAwayLock = "walkAwayLock"
		static let walkAwayDelay = "walkAwayDelay"
		static let screenGlowInDark = "screenGlowInDark"
		static let unlockWithMask = "unlockWithMask"
	}

	private let defaults: UserDefaults

	/// How long "pause" can mean.
	///
	/// Deliberately short options and no "until I turn it back on". A pause you can forget
	/// about is a security feature that quietly stopped running, and the whole reason this
	/// exists is the five minutes where you are screen-sharing or handing the Mac to
	/// somebody — not a way to disable Gaze without admitting it. Turning it off properly
	/// is a setting, and it should look like one.
	enum PauseSpan: String, CaseIterable, Identifiable {
		case fifteen
		case thirty
		case hour

		var id: String { rawValue }

		var seconds: TimeInterval {
			switch self {
			case .fifteen: 15 * 60
			case .thirty: 30 * 60
			case .hour: 60 * 60
			}
		}

		var title: String {
			switch self {
			case .fifteen: tr("For 15 Minutes", "暂停 15 分钟")
			case .thirty: tr("For 30 Minutes", "暂停 30 分钟")
			case .hour: tr("For 1 Hour", "暂停 1 小时")
			}
		}
	}

	/// Lock the Mac when nobody is in front of it.
	///
	/// Off by default. It is the one setting here that can act on its own — everything else
	/// Gaze does happens because the user locked the screen or the Mac woke up, and this
	/// takes an action unprompted. Something like that should be opted into.
	var walkAwayLock: Bool {
		didSet { defaults.set(walkAwayLock, forKey: Key.walkAwayLock) }
	}

	/// How long without input before walk-away lock looks through the camera.
	///
	/// Defaults to the original 20 seconds. Changing it resets the schedule's
	/// pending retry, so a shorter delay can act on the next tick.
	static let walkAwayDelayRange: ClosedRange<Double> = 5...120
	static let walkAwayDelayStep: Double = 5
	static let walkAwayDelayDefault: Double = 20

	var walkAwayDelay: Double {
		didSet { defaults.set(walkAwayDelay, forKey: Key.walkAwayDelay) }
	}

	/// When a temporary pause runs out, or nil when Gaze is armed.
	///
	/// Persisted rather than held in memory, so quitting and relaunching does not silently
	/// re-arm something the user deliberately switched off. Storing the *end time* rather
	/// than a countdown is what makes that work: a pause set before a reboot is either
	/// still in the future or it has expired, and both answers are correct without anyone
	/// having to keep a timer alive.
	var pausedUntil: Date? {
		didSet {
			defaults.set(pausedUntil, forKey: Key.pausedUntil)
			// For what shows Gaze's state outside Settings, such as its tab in Atoll.
			NotificationCenter.default.post(name: Self.pauseChanged, object: nil)
		}
	}

	static let pauseChanged = Notification.Name("com.gazeunlock.Gaze.pauseChanged")

	/// Whether Gaze should stay out of the way right now.
	///
	/// Reads through `pausedUntil` rather than caching, because the answer changes with
	/// the clock and nothing posts a notification when a deadline passes.
	var isPaused: Bool {
		guard let pausedUntil else { return false }
		return pausedUntil > Date()
	}

	/// Ends a pause early.
	func resume() { pausedUntil = nil }

	/// Pauses for a while. Pausing again replaces the deadline rather than extending it,
	/// which is what "pause for 15 minutes" says on the tin.
	func pause(for duration: TimeInterval) {
		pausedUntil = Date().addingTimeInterval(duration)
	}

	/// Which events start a scan automatically. All four are on by default.
	var autoScanTriggers: Set<AutoScanTrigger> {
		didSet { defaults.set(autoScanTriggers.map(\.rawValue).sorted(), forKey: Key.autoScanTriggers) }
	}

	/// Anti-spoof checking on captured frames: always on.
	///
	/// It used to be a switch, off by default. Turning off the check that stops a photo
	/// from unlocking the Mac is not a preference anyone should be offered, and the
	/// model now ships with the app. Kept as a property so callers and the unlock
	/// readiness check read one place; setting it does nothing.
	var livenessEnabled: Bool {
		get { true }
		set {}
	}

	/// Use Touch ID to authorise changes inside the app — un-enrolling, storing a
	/// password. Separate from lock-screen Touch ID.
	var touchIDFallback: Bool {
		didSet { defaults.set(touchIDFallback, forKey: Key.touchIDFallback) }
	}

	/// Require administrator authentication to quit the app.
	var tamperProtection: Bool {
		didSet { defaults.set(tamperProtection, forKey: Key.tamperProtection) }
	}

	/// Refuse to authenticate from virtual or external cameras.
	///
	/// On by default, and there is no good reason to turn it off — it exists as a switch
	/// only so the failure is diagnosable when someone's camera reports oddly.
	var requireBuiltInCamera: Bool {
		didSet { defaults.set(requireBuiltInCamera, forKey: Key.requireBuiltInCamera) }
	}

	var allowExternalCamera: Bool {
		didSet { defaults.set(allowExternalCamera, forKey: Key.allowExternalCamera) }
	}

	/// Fill Apple's own AutoFill password prompt after a face check. Off by default.
	///
	/// Kept in the keychain, not UserDefaults: anything running as the user can
	/// `defaults write` a bool, and this one lets a face enter the Mac password into
	/// a system prompt. Set it to true only after the Touch ID or password check;
	/// missing or unreadable is off.
	var approveAutoFillPrompts: Bool {
		didSet {
			if approveAutoFillPrompts {
				Self.storeAutoFillPromptApproval()
			} else {
				Self.deleteAutoFillPromptApproval()
			}
		}
	}

	/// Fill macOS administrator password prompts after a face check. Off by default.
	///
	/// Kept in the keychain, not UserDefaults: anything running as the user can
	/// `defaults write` a bool, and this one hands out the admin password. Set it to
	/// true only after the Touch ID or password check; missing or unreadable is off.
	var approveAdminPrompts: Bool {
		didSet {
			// A failed write leaves the item missing, which `AdminPromptApproval`
			// re-reads per prompt and treats as off.
			if approveAdminPrompts {
				Self.storeAdminPromptApproval()
			} else {
				Self.deleteAdminPromptApproval()
			}
		}
	}

	private static let adminPromptAccount = "approveAdminPrompts.enabled"
	private static let adminPromptMarker = Data("enabled".utf8)

	/// Same service and accessibility as `Keychain`; written directly here so this
	/// file still builds on its own in the settings tests.
	private static var adminPromptQuery: [String: Any] {
		[kSecClass as String: kSecClassGenericPassword,
		 kSecAttrService as String: "com.gazeunlock.Gaze",
		 kSecAttrAccount as String: adminPromptAccount]
	}

	/// Whether the keychain holds Gaze's enabled marker. Any error reads as off.
	static func adminPromptApprovalIsStored() -> Bool {
		var query = adminPromptQuery
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var item: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
			let data = item as? Data else { return false }
		return data == adminPromptMarker
	}

	@discardableResult
	private static func storeAdminPromptApproval() -> Bool {
		SecItemDelete(adminPromptQuery as CFDictionary)
		let attributes: [String: Any] = [
			kSecValueData as String: adminPromptMarker,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
			kSecAttrSynchronizable as String: false,
		]
		let status = SecItemAdd(adminPromptQuery.merging(attributes) { $1 } as CFDictionary, nil)
		return status == errSecSuccess && adminPromptApprovalIsStored()
	}

	private static func deleteAdminPromptApproval() {
		SecItemDelete(adminPromptQuery as CFDictionary)
	}

	private static let autoFillPromptAccount = "approveAutoFillPrompts.enabled"

	private static var autoFillPromptQuery: [String: Any] {
		[kSecClass as String: kSecClassGenericPassword,
		 kSecAttrService as String: "com.gazeunlock.Gaze",
		 kSecAttrAccount as String: autoFillPromptAccount]
	}

	/// Whether the keychain holds Gaze's enabled marker. Any error reads as off.
	static func autoFillPromptApprovalIsStored() -> Bool {
		var query = autoFillPromptQuery
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var item: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
			let data = item as? Data else { return false }
		return data == adminPromptMarker
	}

	@discardableResult
	private static func storeAutoFillPromptApproval() -> Bool {
		SecItemDelete(autoFillPromptQuery as CFDictionary)
		let attributes: [String: Any] = [
			kSecValueData as String: adminPromptMarker,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
			kSecAttrSynchronizable as String: false,
		]
		let status = SecItemAdd(autoFillPromptQuery.merging(attributes) { $1 } as CFDictionary, nil)
		return status == errSecSuccess && autoFillPromptApprovalIsStored()
	}

	private static func deleteAutoFillPromptApproval() {
		SecItemDelete(autoFillPromptQuery as CFDictionary)
	}

	/// Completed responses required for Mac unlock; existing installations default to two.
	var unlockMovementCount: UnlockMovementCount {
		didSet { defaults.set(unlockMovementCount.rawValue, forKey: Key.unlockMovementCount) }
	}

	/// Whether "Look at the light" is one of the movements Gaze picks from. On by default.
	var lookMovement: Bool {
		didSet { defaults.set(lookMovement, forKey: Key.lookMovement) }
	}

	/// Unlock on the first frame that matches (and passes the photo and screen check)
	/// instead of holding the match. Chosen per movement count, since the trade-off
	/// differs: on by default with none or one movement, off with two.
	func instantUnlock(for count: UnlockMovementCount) -> Bool {
		defaults.object(forKey: "instantUnlock.\(count.rawValue)") as? Bool ?? (count != .two)
	}

	func setInstantUnlock(_ on: Bool, for count: UnlockMovementCount) {
		defaults.set(on, forKey: "instantUnlock.\(count.rawValue)")
		instantUnlockRevision += 1
	}

	/// Bumped when an instant-unlock choice changes, so Settings redraws.
	var instantUnlockRevision = 0

	/// Movements Gaze may not ask for, as LivenessChallenge.Movement raw values
	/// ("turn", "nod", "blink", "openMouth", "followLight"). Empty means all.
	var disabledMovements: Set<String> {
		didSet { defaults.set(Array(disabledMovements).sorted(), forKey: Key.disabledMovements) }
	}

	/// Strictness of the lock-screen face match; existing installations default to standard.
	var recognitionSensitivity: RecognitionSensitivity {
		didSet { defaults.set(recognitionSensitivity.rawValue, forKey: Key.recognitionSensitivity) }
	}

	/// How far away Gaze can recognise a face; existing installations default to standard.
	var detectionDistance: DetectionDistance {
		didSet { defaults.set(detectionDistance.rawValue, forKey: Key.detectionDistance) }
	}

	/// Whether Gaze keeps its icon in the menu bar. On by default.
	/// One anonymous heartbeat a day (see `Telemetry`). On unless turned off.
	var shareUsage: Bool {
		didSet { defaults.set(shareUsage, forKey: Key.shareUsage) }
	}

	var showsMenuBarIcon: Bool {
		didSet {
			defaults.set(showsMenuBarIcon, forKey: Key.showsMenuBarIcon)
			NotificationCenter.default.post(name: .gazeMenuBarVisibilityChanged, object: nil)
		}
	}

	var unlockBackend: UnlockBackendKind {
		didSet { defaults.set(unlockBackend.rawValue, forKey: Key.unlockBackend) }
	}

	/// Whether the lock screen may light its edges in a dark room so the camera
	/// can see a face. On by default.
	var screenGlowInDark: Bool {
		didSet { defaults.set(screenGlowInDark, forKey: Key.screenGlowInDark) }
	}

	/// Whether a face may unlock while wearing a mask, matched on the upper face
	/// only. Off by default, and only offered for faces enrolled with upper-face
	/// prints.
	var unlockWithMask: Bool {
		didSet { defaults.set(unlockWithMask, forKey: Key.unlockWithMask) }
	}

	// MARK: - Notch

	var notchStyle: NotchStyle {
		didSet { defaults.set(notchStyle.rawValue, forKey: Key.notchStyle) }
	}

	/// The panel on screens with a notch, or a camera in the screen.
	var panelShape: PanelShape {
		didSet { defaults.set(panelShape.rawValue, forKey: Key.panelShape) }
	}

	/// The panel on screens with neither (an external display, an older Mac), once picked.
	/// Benteltje's idea: what suits a notch can look odd hanging from a plain menu bar.
	var notchlessPanelShapeChoice: PanelShape? {
		didSet { defaults.set(notchlessPanelShapeChoice?.rawValue, forKey: Key.notchlessPanelShape) }
	}

	/// Until one is picked, the same as with a notch; the Camera shape needs a camera in the
	/// screen, so it floats there instead.
	var notchlessPanelShape: PanelShape {
		notchlessPanelShapeChoice ?? (panelShape == .dynamicIsland ? .island : panelShape)
	}

	/// The panel picked for one display, by the display's ID, kept after it is unplugged so it
	/// comes back as it was. A display with none follows the notch and no-notch choices above.
	var displayPanelShapes: [String: String] {
		didSet { defaults.set(displayPanelShapes, forKey: Key.displayPanelShapes) }
	}
	/// Each display's name as it was last seen, by its ID.
	var displayNames: [String: String] {
		didSet { defaults.set(displayNames, forKey: Key.displayNames) }
	}

	/// The panel one display shows, if one was picked for it.
	func panelShape(forDisplay id: String) -> PanelShape? {
		displayPanelShapes[id].flatMap(PanelShape.init(rawValue:))
	}

	var glyphPlacement: GlyphPlacement {
		didSet { defaults.set(glyphPlacement.rawValue, forKey: Key.glyphPlacement) }
	}

	/// Whether the lock-screen panel plays the bundled native unlock animation instead
	/// of drawing its own head.
	///
	/// On by default: the native clips are what a person expects an unlock to look like,
	/// and the drawn head is still there the moment this is switched off.
	/// Always the Face ID mark now: the drawn head it could be switched back to is gone, and
	/// with it the switch. Kept as a property so everything reading it reads one answer.
	var nativeUnlockAnimation: Bool { true }

	/// Which set of native unlock clips to play.
	var unlockAnimationColour: UnlockAnimationColour {
		didSet { defaults.set(unlockAnimationColour.rawValue, forKey: Key.unlockAnimationColour) }
	}

	var appTheme: AppTheme {
		didSet { defaults.set(appTheme.rawValue, forKey: Key.appTheme) }
	}

	/// The app's own colour, picked like the Mac's accent colour: empty follows the Mac, a
	/// name is one of the swatches, six hex digits is a colour of your own. It tints the
	/// window's glass, the sidebar and rim with it, and is the accent of every control.
	var appColour: String {
		didSet { defaults.set(appColour, forKey: Key.appColour) }
	}

	/// How strongly the app's colour washes through the sidebar and rim, 0 to 0.6.
	var appColourStrength: Double {
		didSet { defaults.set(appColourStrength, forKey: Key.appColourStrength) }
	}

	/// Every corner follows the window's curve, a rim's width in from it, with lit glass rims;
	/// off, the plainer and smaller corners of a standard Mac window.
	var concentricCorners: Bool {
		didSet { defaults.set(concentricCorners, forKey: Key.concentricCorners) }
	}

	/// Whether browsers and the Mac's AutoFill may ask Gaze for a saved password. Off by
	/// default: nothing outside Gaze can ask until the person turns it on.
	var autofillEnabled: Bool {
		didSet { defaults.set(autofillEnabled, forKey: Key.autofillEnabled) }
	}

	/// Settings' pages turn the other way under two fingers.
	var invertPageSwipe: Bool {
		didSet { defaults.set(invertPageSwipe, forKey: Key.invertPageSwipe) }
	}

	/// 0 = fully opaque, 1 = fully clear. Only applies to the semi-glass style.
	var notchTransparency: Double {
		didSet { defaults.set(notchTransparency, forKey: Key.notchTransparency) }
	}

	/// The colour in the notch's glass as "RRGGBB", empty for none.
	var notchTint: String {
		didSet { defaults.set(notchTint, forKey: Key.notchTint) }
	}

	var notchTintStrength: Double {
		didSet { defaults.set(notchTintStrength, forKey: Key.notchTintStrength) }
	}

	/// How far down a connected panel the notch's black runs before it is glass, 0 to 1.
	var notchBlackReach: Double {
		didSet { defaults.set(notchBlackReach, forKey: Key.notchBlackReach) }
	}

	/// Whether the notch companion shows movement guidance and status text.
	///
	/// Display only: it hides the caption words and their symbols, never the mark
	/// itself, and it changes nothing about what Gaze checks or when it unlocks.
	var showNotchCaptions: Bool {
		didSet { defaults.set(showNotchCaptions, forKey: Key.showNotchCaptions) }
	}

	/// Points added to the measured notch size, so a panel that sits slightly wrong on
	/// unusual hardware can be nudged rather than requiring a rebuild.
	var notchHeightAdjust: Double {
		didSet { defaults.set(notchHeightAdjust, forKey: Key.notchHeightAdjust) }
	}

	var notchWidthAdjust: Double {
		didSet { defaults.set(notchWidthAdjust, forKey: Key.notchWidthAdjust) }
	}

	/// Publishes Gaze's status feed (`GazeStatusBroadcast`) for apps like DynamicLake.
	/// Off by default: distributed notifications are readable by every process on the Mac.
	var broadcastStatus: Bool {
		didSet {
			defaults.set(broadcastStatus, forKey: Key.broadcastStatus)
			if broadcastStatus, !oldValue { GazeStatusBroadcast.hello() }
		}
	}

	/// Shows Gaze's status in Atoll's notch (`AtollBridge`). Off by default, like the
	/// status feed it mirrors.
	var showInAtoll: Bool {
		didSet { defaults.set(showInAtoll, forKey: Key.showInAtoll) }
	}

	/// What Gaze shows in Atoll once it's on: scans and results as live activities in the notch,
	/// a line on the lock screen, and a Gaze tab in the open notch. The first two start on; the
	/// tab starts off, because Atoll keeps room for only two extension tabs.
	var atollActivities: Bool {
		didSet { defaults.set(atollActivities, forKey: Key.atollActivities) }
	}
	var atollLockScreen: Bool {
		didSet { defaults.set(atollLockScreen, forKey: Key.atollLockScreen) }
	}
	var atollNotchTab: Bool {
		didSet { defaults.set(atollNotchTab, forKey: Key.atollNotchTab) }
	}

	/// Opens General › Developer: tools for testing Gaze and a guide for AI agents. Off by
	/// default. Nothing it shows can unlock, scan on its own or change a security setting.
	var developerMode: Bool {
		didSet { defaults.set(developerMode, forKey: Key.developerMode) }
	}

	private convenience init() {
		self.init(defaults: .standard)
	}

	init(defaults: UserDefaults) {
		self.defaults = defaults
		pausedUntil = defaults.object(forKey: Key.pausedUntil) as? Date
		walkAwayLock = defaults.bool(forKey: Key.walkAwayLock)
		let storedWalkAwayDelay = defaults.object(forKey: Key.walkAwayDelay) as? Double
		walkAwayDelay = min(max(storedWalkAwayDelay ?? Self.walkAwayDelayDefault,
			Self.walkAwayDelayRange.lowerBound), Self.walkAwayDelayRange.upperBound)
		touchIDFallback = defaults.object(forKey: Key.touchIDFallback) as? Bool ?? true
		tamperProtection = defaults.bool(forKey: Key.tamperProtection)
		requireBuiltInCamera = defaults.object(forKey: Key.requireBuiltInCamera) as? Bool ?? true
		allowExternalCamera = defaults.object(forKey: Key.allowExternalCamera) as? Bool ?? false
		// The old UserDefaults copies are ignored: only the keychain items turn these on.
		defaults.removeObject(forKey: Key.approveAdminPrompts)
		defaults.removeObject(forKey: Key.approveAutoFillPrompts)
		approveAdminPrompts = Self.adminPromptApprovalIsStored()
		approveAutoFillPrompts = Self.autoFillPromptApprovalIsStored()
		unlockMovementCount = UnlockMovementCount.resolve(
			stored: defaults.object(forKey: Key.unlockMovementCount))
		lookMovement = defaults.object(forKey: Key.lookMovement) as? Bool ?? true
		disabledMovements = Set(defaults.stringArray(forKey: Key.disabledMovements)
			?? (defaults.object(forKey: Key.lookMovement) as? Bool == false ? ["followLight"] : []))
		recognitionSensitivity =
			defaults.string(forKey: Key.recognitionSensitivity)
			.flatMap(RecognitionSensitivity.init(rawValue:)) ?? .standard
		detectionDistance =
			defaults.string(forKey: Key.detectionDistance)
			.flatMap(DetectionDistance.init(rawValue:)) ?? .standard
		showsMenuBarIcon = defaults.object(forKey: Key.showsMenuBarIcon) as? Bool ?? true
		shareUsage = defaults.object(forKey: Key.shareUsage) as? Bool ?? true
		unlockBackend =
			defaults.string(forKey: Key.unlockBackend)
			.flatMap(UnlockBackendKind.init(rawValue:)) ?? .none
		screenGlowInDark = defaults.object(forKey: Key.screenGlowInDark) as? Bool ?? true
		unlockWithMask = defaults.object(forKey: Key.unlockWithMask) as? Bool ?? false
		if let storedTriggers = defaults.stringArray(forKey: Key.autoScanTriggers) {
			autoScanTriggers = Set(storedTriggers.compactMap(AutoScanTrigger.init(rawValue:)))
		} else {
			autoScanTriggers = Set(AutoScanTrigger.allCases)
		}


		notchStyle =
			defaults.string(forKey: Key.notchStyle)
			// "semiLiquidGlass" was Frosted glass, before the real material replaced it.
			.flatMap { $0 == "semiLiquidGlass" ? .liquidGlass : NotchStyle(rawValue: $0) } ?? .normal
		panelShape =
			defaults.string(forKey: Key.panelShape)
			.flatMap(PanelShape.init(rawValue:)) ?? .attached
		displayPanelShapes = defaults.dictionary(forKey: Key.displayPanelShapes) as? [String: String] ?? [:]
		displayNames = defaults.dictionary(forKey: Key.displayNames) as? [String: String] ?? [:]
		notchlessPanelShapeChoice =
			defaults.string(forKey: Key.notchlessPanelShape)
			.flatMap(PanelShape.init(rawValue:))
			.map { $0 == .dynamicIsland ? .island : $0 }
		glyphPlacement =
			defaults.string(forKey: Key.glyphPlacement)
			.flatMap(GlyphPlacement.init(rawValue:)) ?? .centred
		// Read as an NSNumber, not a Bool: `defaults.bool` answers false for a key that
		// has simply never been written, which would silently switch the animation off
		// for every installation that predates the setting.
		// Gaze's colour is the default, and everyone moves to it once when it arrives; a
		// colour picked after that stays picked.
		if !defaults.bool(forKey: "unlockAnimationColourAppDefault") {
			defaults.set(true, forKey: "unlockAnimationColourAppDefault")
			defaults.set(UnlockAnimationColour.app.rawValue, forKey: Key.unlockAnimationColour)
		}
		unlockAnimationColour =
			defaults.string(forKey: Key.unlockAnimationColour)
			.flatMap(UnlockAnimationColour.init(rawValue:)) ?? .app
		appTheme =
			defaults.string(forKey: Key.appTheme)
			// "glass" was Semi Liquid Glass, a dark theme that has since gone.
			.flatMap { $0 == "glass" ? .dark : AppTheme(rawValue: $0) } ?? .system
		appColour = defaults.string(forKey: Key.appColour) ?? ""
		appColourStrength = defaults.object(forKey: Key.appColourStrength) as? Double ?? 0.18
		concentricCorners = defaults.object(forKey: Key.concentricCorners) as? Bool ?? true
		autofillEnabled = defaults.bool(forKey: Key.autofillEnabled)
		invertPageSwipe = defaults.bool(forKey: Key.invertPageSwipe)
		notchTransparency = defaults.object(forKey: Key.notchTransparency) as? Double ?? 0.5
		notchTint = defaults.string(forKey: Key.notchTint) ?? ""
		notchTintStrength = defaults.object(forKey: Key.notchTintStrength) as? Double ?? 0.4
		notchBlackReach = defaults.object(forKey: Key.notchBlackReach) as? Double ?? 0.5
		if let storedCaptions = defaults.object(forKey: Key.showNotchCaptions) as? NSNumber,
			CFGetTypeID(storedCaptions) == CFBooleanGetTypeID() {
			showNotchCaptions = storedCaptions.boolValue
		} else {
			showNotchCaptions = true
		}
		notchHeightAdjust = defaults.double(forKey: Key.notchHeightAdjust)
		notchWidthAdjust = defaults.double(forKey: Key.notchWidthAdjust)
		broadcastStatus = defaults.bool(forKey: Key.broadcastStatus)
		showInAtoll = defaults.bool(forKey: Key.showInAtoll)
		atollActivities = defaults.object(forKey: Key.atollActivities) as? Bool ?? true
		// Off until chosen: it repeats what Gaze's own panel already shows, in the middle of the
		// lock screen.
		atollLockScreen = defaults.object(forKey: Key.atollLockScreen) as? Bool ?? false
		atollNotchTab = defaults.bool(forKey: Key.atollNotchTab)
		developerMode = defaults.bool(forKey: Key.developerMode)
	}
}

extension Notification.Name {
	/// Posted from `showsMenuBarIcon`'s didSet so the menu bar icon follows the setting.
	static let gazeMenuBarVisibilityChanged = Notification.Name("GazeMenuBarVisibilityChanged")
}
