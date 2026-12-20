import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
	var onboardingSection: some View {
		SettingsSection(title: tr("Getting Started", "上手指引")) {
			SettingsNavigationRow(
				title: tr("Welcome to Gaze", "欢迎使用 Gaze"),
				detail: tr("Reopen the setup walkthrough.", "重新打开设置引导。")
			) {
				SetupRequest.beginOnboarding()
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "enrollment")
			}
			RowDivider()
			SettingsNavigationRow(
				title: tr("Movement guide", "动作指南"),
				detail: tr("Preview the prompts with the camera off.", "在关闭相机的情况下预览提示。")
			) {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "movement-guide")
			}
		}
	}

	/// One switch, and while it's on, the way into General › Developer. At the foot of General,
	/// above Getting Started, where someone who never wants it won't trip over it.
	var developerSection: some View {
		SettingsSection(title: tr("Developer", "开发者")) {
			SettingToggle(
				title: tr("Developer mode", "开发者模式"),
				detail: tr("Tools for testing Gaze, and a guide for AI agents that work with it",
					"用于测试 Gaze 的工具，以及给使用它的 AI 智能体的指南"),
				symbol: "hammer",
				isOn: $settings.developerMode.animation(.smooth(duration: 0.3)))
			if settings.developerMode {
				RowDivider()
				Button { open(.developer) } label: {
					SettingRow(
						title: tr("Developer tools", "开发者工具"),
						detail: tr("Test recognition, pictures, the agent guide and recent events",
							"测试识别、图片、智能体指南和最近的事件"),
						symbol: "wrench.and.screwdriver"
					) {
						Image(systemName: "chevron.right")
							.font(Typography.detail.weight(.semibold))
							.foregroundStyle(Theme.tertiaryLabel)
							.accessibilityHidden(true)
					}
					.contentShape(.rect)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(tr("Developer tools", "开发者工具"))
				.transition(.opacity)
			}
		}
	}

	/// General › Developer: a page inside General, laid out like a face's page.
	var developerPage: some View {
		ScrollView {
			DeveloperPage(canTest: store.isEnrolled)
				.frame(maxWidth: Self.contentWidth, alignment: .leading)
				.frame(maxWidth: .infinity)
				.padding(.horizontal, 24)
				// Inside a page the toolbar always carries the breadcrumb, so it keeps clear of it.
				.padding(.top, 62)
				.padding(.bottom, 24)
		}
		.scrollIndicators(.never)
		.mask { ScrollEdgeFade(underTitle: true) }
	}

	@ViewBuilder var behaviourSection: some View {
		SettingsSection(title: tr("This Mac", "这台 Mac"),
			footer: behaviourFooter) {
			SettingRow(title: tr("Reverse page swipes", "反向翻页"),
				detail: tr("Two fingers to the left go back a page instead of on", "双指向左返回上一页，而不是前往下一页"),
				symbol: "hand.draw") {
				Toggle(tr("Reverse page swipes", "反向翻页"), isOn: $settings.invertPageSwipe)
					.labelsHidden()
					.toggleStyle(.switch)
			}
			RowDivider()
			SettingRow(
				title: tr("Language", "语言"),
				detail: tr("Switches the whole interface immediately.", "立即切换整个界面语言。"),
				symbol: "globe"
			) {
				SettingsChoiceMenu(title: tr("Language", "语言"),
					values: Array(AppLanguage.allCases),
					selection: Binding(
						get: { localization.language },
						set: { localization.language = $0 })) { $0.title }
			}

			RowDivider()
			SettingToggle(
				title: tr("Open at login", "登录时打开"),
				detail: loginItemNeedsApproval
					? tr("Waiting for approval in System Settings.", "正在等待在“系统设置”中批准。") : nil,
				// Grey, like Login Items in System Settings — and because `Theme.faceID` is
				// documented as Gaze identity only. A power button is not Gaze.
				symbol: "power",
				isOn: Binding(
					get: { loginItemEnabled || loginItemNeedsApproval },
					set: { setLoginItemEnabled($0) }))

			if loginItemNeedsApproval || loginItemError != nil {
				RowDivider()
				SettingRow(
					title: loginItemError == nil
						? tr("Approval needed", "需要批准")
						: tr("Open at login couldn’t be changed", "无法更改“登录时打开”"),
					detail: loginItemError,
					symbol: "exclamationmark.circle"
				) {
					Button(tr("Open Login Items", "打开登录项")) { SMAppService.openSystemSettingsLoginItems() }
						.gazeButton()
				}
			}

			RowDivider()
			SettingToggle(
				title: tr("Ask for a password before quitting", "退出前要求输入密码"),
				symbol: "lock.fill",
				isOn: bind(\.tamperProtection))

			RowDivider()
			SettingToggle(
				title: tr("Show in menu bar", "在菜单栏中显示"),
				detail: tr("Open Gaze from Spotlight or Finder when it’s hidden", "隐藏时可从聚焦搜索或访达打开 Gaze"),
				symbol: "menubar.rectangle",
				isOn: $settings.showsMenuBarIcon)

			RowDivider()
			SettingToggle(
				title: tr("Share anonymous usage", "共享匿名使用情况"),
				detail: tr("Once a day: that Gaze is running, its version and which features are on. Never your face, passwords, apps or places.",
					"每天一次：Gaze 正在运行、它的版本以及开启了哪些功能。绝不包括你的面容、密码、应用或地点。"),
				symbol: "chart.bar",
				isOn: $settings.shareUsage)
		}

		SettingsSection(title: tr("Other notch apps", "其他刘海应用")) {
			SettingToggle(
				title: tr("Share status with other apps", "与其他应用共享状态"),
				detail: tr(
					"Lets apps like DynamicLake show when Gaze is scanning or unlocking. Never shares your face or password.",
					"允许 DynamicLake 等应用显示 Gaze 正在扫描或解锁。绝不会共享你的面容或密码。"),
				symbol: "dot.radiowaves.left.and.right",
				isOn: $settings.broadcastStatus)

			RowDivider()
			SettingToggle(
				title: tr("Show in Atoll", "在 Atoll 中显示"),
				detail: tr("Scanning, movement prompts and unlocks in Atoll’s notch. Atoll asks you to allow Gaze the first time.",
					"在 Atoll 的刘海中显示扫描、动作提示和解锁。首次使用时 Atoll 会请你允许 Gaze。"),
				symbol: "rectangle.topthird.inset.filled",
				isOn: $settings.showInAtoll)
				.onChange(of: settings.showInAtoll) { _, isOn in
					if isOn { AtollBridge.shared.requestAuthorization() } else { AtollBridge.shared.dismissAll() }
				}
		}
	}

	func setLoginItemEnabled(_ requested: Bool) {
		let succeeded = LoginItem.setEnabled(requested)
		loginItemFailedRequest = succeeded ? nil : requested
		loginItemError =
			succeeded
			? nil
			: tr(
				"Couldn’t change Open at login. Review Login Items in System Settings, then try again.",
				"无法更改“登录时打开”。请在“系统设置”中检查登录项，然后重试。")
		refreshLoginItemState()
	}

	func refreshLoginItemState() {
		loginItemEnabled = LoginItem.isEnabled
		loginItemNeedsApproval = LoginItem.needsApproval
		if let requested = loginItemFailedRequest,
			requested == (loginItemEnabled || loginItemNeedsApproval) {
			loginItemError = nil
			loginItemFailedRequest = nil
		}
	}

	/// Sync only the presence watcher; changing this switch must not restart unlock.
	var walkAwayBinding: Binding<Bool> {
		Binding(
			get: { settings.walkAwayLock },
			set: {
				settings.walkAwayLock = $0
				AppServices.shared.syncPresenceWatcher()
			})
	}

	var walkAwayNeedsAttention: Bool {
		!AppServices.executionPolicy.permitsAutomaticLocking || !cameraGranted || !accessibilityGranted
	}

	@ViewBuilder
	var walkAwayNotice: some View {
		if !AppServices.executionPolicy.permitsAutomaticLocking {
			StatusLine(
				kind: .warning,
				message: tr("Automatic locking is disabled for this diagnostic session.", "此诊断会话中已禁用自动锁定。"))
		} else {
			VStack(alignment: .leading, spacing: 0) {
				StatusLine(kind: .warning, message: walkAwayPermissionMessage)
				HStack(spacing: 6) {
					if !cameraGranted {
						Button(tr("Open Camera Settings", "打开相机设置")) { openPrivacySettings("Privacy_Camera") }
							.gazeButton()
							.fixedSize()
					}
					if !accessibilityGranted {
						Button(tr("Review Accessibility", "检查辅助功能")) { openSetup(at: .permission) }
							.gazeButton()
							.fixedSize()
					}
				}
				.padding(.horizontal, Theme.rowInset)
				.padding(.bottom, 10)
			}
		}
	}

	var walkAwayPermissionMessage: String {
		switch (cameraGranted, accessibilityGranted) {
		case (false, false):
			return tr(
				"Camera and Accessibility access are off, so walk-away lock can neither check nor lock.",
				"相机和“辅助功能”权限均已关闭，因此离开锁定既无法检查也无法锁定。")
		case (false, true):
			return tr("Camera access is off, so walk-away lock cannot check.", "相机权限已关闭，因此离开锁定无法进行检查。")
		case (true, false):
			return tr(
				"Accessibility access is off, so walk-away lock cannot lock the Mac.",
				"“辅助功能”权限已关闭，因此离开锁定无法锁定这台 Mac。")
		case (true, true):
			return ""
		}
	}

	var behaviourFooter: String {
		var notes: [String] = []
		if loginItemNeedsApproval {
			notes.append(tr("Approve Gaze in System Settings › General › Login Items.", "在“系统设置”›“通用”›“登录项”中批准 Gaze。"))
		}
		notes.append(tr("Gaze only watches for your screen locking while it's running.", "Gaze 仅在运行时监视你的屏幕是否锁定。"))
		return notes.joined(separator: " ")
	}

	// MARK: - Appearance

	var updatesSection: some View {
		UpdatesCard(version: updates.currentVersion, releases: releases) { SettingsDesk() }
	}

	// MARK: - Actions
}

/// Which events start a scan on their own, each one on or off.
struct ScanTriggerChoices: View {
	@Binding var selection: Set<Preferences.AutoScanTrigger>

	var body: some View {
		HStack(spacing: 16) {
			ForEach(Preferences.AutoScanTrigger.allCases, id: \.self) { trigger in
				let isOn = selection.contains(trigger)
				Button {
					if isOn { selection.remove(trigger) } else { selection.insert(trigger) }
				} label: {
					HStack(spacing: 5) {
						// Ticks, not radio dots: any of them can be on together.
						Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
							.font(.system(size: 12, weight: .semibold))
							.foregroundStyle(isOn ? Color.accentColor : Theme.secondaryLabel)
						Text(trigger.title)
							.font(Typography.control)
							.foregroundStyle(isOn ? Theme.label : Theme.secondaryLabel)
					}
					.padding(.vertical, 4)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(trigger.detail)
				.accessibilityLabel(trigger.title)
				.accessibilityValue(isOn ? tr("On", "开") : tr("Off", "关"))
				.accessibilityAddTraits(isOn ? .isSelected : [])
			}
		}
		.fixedSize()
	}
}
