import AppKit
import AVFoundation
import Darwin
import SwiftUI
import os

/// Whether the menu bar icon is currently shown, following `showsMenuBarIcon`.
///
/// The `MenuBarExtra` scene above exists only while this is true, so flipping the
/// Settings switch removes or re-adds the icon without relaunching. A shared object
/// rather than `@State` on the App: nothing else can reach into the App struct to
/// flip it when the preference changes, and `applicationShouldHandleReopen` reads
/// the same value outside any view.
@MainActor
final class MenuBarVisibility: ObservableObject {
	static let shared = MenuBarVisibility()

	/// Publishes only real changes. SwiftUI writes the `isInserted` binding back
	/// while it rebuilds scenes, and `@Published` announces every write, even an
	/// equal one: that rebuilt the App body, which wrote the binding again, until
	/// opening Settings overflowed the stack and Gaze crashed.
	var isVisible: Bool {
		get { visible }
		set {
			guard newValue != visible else { return }
			objectWillChange.send()
			visible = newValue
		}
	}

	private var visible = Preferences.shared.showsMenuBarIcon

	private var observer: NSObjectProtocol?

	private init() {
		observer = NotificationCenter.default.addObserver(
			forName: .gazeMenuBarVisibilityChanged, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.isVisible = Preferences.shared.showsMenuBarIcon
			}
		}
	}
}

struct GazeStatusItemLabel: View {
	var body: some View {
		Image(nsImage: GazeBrand.menuBarIcon)
			.renderingMode(.template)
			.accessibilityLabel("Gaze")
			.background(SettingsOpenerSetup())
	}
}

struct MenuBarContent: View {

	/// Just the time, in whatever form this Mac writes times. Built once — a
	/// `DateFormatter` per menu redraw is a surprising amount of work for six characters.
	private static let clock: DateFormatter = {
		let formatter = DateFormatter()
		formatter.timeStyle = .short
		formatter.dateStyle = .none
		return formatter
	}()

	let store: FaceEnrollmentStore
	let lockout: LockoutManager

	@Environment(\.openWindow) private var openWindow
	@State private var preferences = Preferences.shared

	private var menuStatus: String {
		switch AppServices.executionPolicy {
		case .uiReview: return tr("UI review: unlocking is off", "UI 审阅：解锁已关闭")
		case .scanOnly: return tr("Scan-only mode: unlocking is off", "仅扫描模式：解锁已关闭")
		case .browserOnly: return tr("Browser approvals only", "仅浏览器审批")
		case .normal: break
		}
		if lockout.isLockedOut { return tr("Locked out. Your password is needed", "已锁定，需要输入密码") }
		if !store.isEnrolled { return tr("No face enrolled", "未录入面容") }
		if preferences.isPaused {
			return tr(
				"Paused until \(Self.clock.string(from: preferences.pausedUntil ?? Date()))",
				"已暂停至 \(Self.clock.string(from: preferences.pausedUntil ?? Date()))")
		}
		if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { return tr("Camera access needed", "需要相机权限") }
		if !PasswordReplaySafety.isEnabled { return tr("Mac unlocking is off", "Mac 解锁已关闭") }
		if preferences.unlockBackend == .none { return tr("Recognition only", "仅识别") }
		let backend: UnlockBackend = switch preferences.unlockBackend {
		case .none: NoUnlockBackend()
		case .authPlugin: AuthPluginUnlockBackend()
		case .keystroke: KeystrokeUnlockBackend()
		}
		switch backend.readiness() {
		case .ready: return tr("Gaze is ready", "Gaze 已就绪")
		case .needsSetup, .unavailable: return tr("Unlock needs attention. Open Settings", "解锁需要处理，请打开设置")
		}
	}

	/// Whether the status row opens Settings: the same conditions as
	/// `menuStatus`, minus the informational states (ready, paused,
	/// recognition-only, restricted execution modes). Matched on conditions,
	/// never on the displayed strings.
	private var menuStatusOpensSettings: Bool {
		switch AppServices.executionPolicy {
		case .uiReview, .scanOnly, .browserOnly: return false
		case .normal: break
		}
		if lockout.isLockedOut { return true }
		if !store.isEnrolled { return true }
		if preferences.isPaused { return false }
		if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { return true }
		if !PasswordReplaySafety.isEnabled { return true }
		if preferences.unlockBackend == .none { return false }
		let backend: UnlockBackend = switch preferences.unlockBackend {
		case .none: NoUnlockBackend()
		case .authPlugin: AuthPluginUnlockBackend()
		case .keystroke: KeystrokeUnlockBackend()
		}
		switch backend.readiness() {
		case .ready: return false
		case .needsSetup, .unavailable: return true
		}
	}

	var body: some View {
		// Problem states open Settings; informational states stay text. The row
		// never toggles, enrolls, or unlocks — it only presents Settings.
		if menuStatusOpensSettings {
			Button {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "settings")
			} label: {
				Label(menuStatus, systemImage: "exclamationmark.triangle")
			}
		} else {
			Label(menuStatus, systemImage: preferences.isPaused ? "pause.circle" : "faceid")
		}

		Divider()

		// Quick actions, above the windows that open. Locking is the thing you came here
		// to do; the rest is configuration.
		if store.isEnrolled {
			if preferences.isPaused {
				Button(tr("Resume Gaze", "恢复 Gaze"), systemImage: "play.circle") { preferences.resume() }
			} else {
				Menu(tr("Pause Gaze", "暂停 Gaze"), systemImage: "pause.circle") {
					ForEach(Preferences.PauseSpan.allCases) { span in
						Button(span.title) { preferences.pause(for: span.seconds) }
					}
				}
			}
			Button(tr("Lock Screen Now", "立即锁定屏幕"), systemImage: "lock") { ScreenLock.now() }
				.keyboardShortcut("l")

			Divider()
		}

		// Shown whether or not a face is enrolled — there can be more than one now,
		// and the menu was the only way in for anyone who never opens Settings.
		if store.canAddFace {
			Button(store.isEnrolled ? tr("Add a Face…", "添加面容…") : tr("Set Up Gaze…", "设置 Gaze…"),
				systemImage: store.isEnrolled ? "person.crop.circle.badge.plus" : "faceid") {
				if store.isEnrolled { SetupRequest.begin() } else { SetupRequest.beginOnboarding() }
				AppActivation.bringToFront()
				openWindow(id: "enrollment")
			}
		}
		if store.isEnrolled {
			Button(tr("Test Recognition…", "测试识别…"), systemImage: "viewfinder") {
				AppActivation.bringToFront()
				openWindow(id: "test")
			}
		}
		Button(tr("Settings…", "设置…"), systemImage: "gearshape") {
			AppActivation.bringToFront(userInitiated: true)
			openWindow(id: "settings")
		}

		Divider()

		LanguageMenu()

		Divider()

		Button(tr("Quit Gaze", "退出 Gaze"), systemImage: "power") { NSApp.terminate(nil) }
			.keyboardShortcut("q")
	}
}

/// A submenu that switches the interface language in place.
///
/// In the menu bar as well as Settings because it is the one setting someone who cannot
/// read the current language needs to reach without reading a menu first. Each language
/// names itself, so the choice is legible in either state.
private struct LanguageMenu: View {

	@State private var localization = Localization.shared

	var body: some View {
		Menu(tr("Language", "语言"), systemImage: "globe") {
			ForEach(AppLanguage.allCases) { language in
				Button {
					localization.language = language
				} label: {
					if localization.language == language {
						Label(language.title, systemImage: "checkmark")
					} else {
						Text(language.title)
					}
				}
			}
		}
	}
}
