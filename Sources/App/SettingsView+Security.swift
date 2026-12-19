import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
	/// Two groups, not one.
	///
	/// Five switches under a single unlabelled heading mixed two different questions — how
	/// hard Gaze is to fool, and how the app behaves on this Mac. Splitting them is also
	/// what lets the icon colours mean something: the first group is the hardening group and
	/// reads as one family, the second is plumbing and stays grey.
	/// What Gaze has been allowed to do, and a way to change it.
	///
	/// There was no such group. Both permissions were asked for once during setup and then
	/// never mentioned again — and because the setup flow skips a step whose answer is
	/// already on disk, the screen that asked for Accessibility became unreachable the
	/// moment it was granted. So the two things the app cannot work without had no status
	/// anywhere in the interface, and revoking one in System Settings left Gaze silently
	/// unable to type a password with nothing on screen saying why.
	///
	/// Refreshed when Settings appears or the app becomes active (see
	/// `refreshExternalState`): both can still be changed in System Settings while
	/// this window is open, so the rows show the last refresh rather than a live read.
	var permissionsSection: some View {
		SettingsSection(
			title: tr("Permissions", "权限"),
			info: tr(
				"Gaze needs the camera to see you and Accessibility to type your password. Input Monitoring is optional and only lets Space try again.",
				"Gaze 需要相机才能看到你，需要“辅助功能”权限才能输入密码。“输入监控”是可选的，仅用于让空格键重试。")
		) {
			SettingRow(
				title: tr("Camera", "相机"),
				detail: cameraAccessGranted
					? tr("Allowed", "已允许") : tr("Not allowed, so Gaze can't see you", "未允许，Gaze 看不到你"),
				symbol: "camera.fill",
				symbolTint: cameraAccessGranted ? nil : Theme.warning
			) {
				Button(tr("Open Settings", "打开设置")) {
					openPrivacySettings("Privacy_Camera")
				}
				.gazeButton()
				.fixedSize()
			}

			RowDivider(inset: 0)
			SettingRow(
				title: tr("Accessibility", "辅助功能"),
				detail: accessibilityGranted
					? tr("Allowed", "已允许")
					: tr("Not allowed. If Gaze is already on, remove it and add it again.", "未允许。如果 Gaze 已在列表中，请先移除再重新添加。"),
				symbol: "accessibility",
				symbolTint: accessibilityGranted ? nil : Theme.warning
			) {
				// Once granted there is nothing to review, so it matches the Camera row.
				if accessibilityGranted {
					Button(tr("Open Settings", "打开设置")) { openPrivacySettings("Privacy_Accessibility") }
						.gazeButton()
						.fixedSize()
				} else {
					Button(tr("Review", "检查")) { openSetup(at: .permission) }
						.gazeButton()
						.fixedSize()
				}
			}

			RowDivider(inset: 0)
			// Optional: without it everything works except Space to try again.
			SettingRow(
				title: tr("Input Monitoring", "输入监控"),
				detail: inputMonitoringDetail,
				symbol: "keyboard"
			) {
				Button(inputMonitoringGranted ? tr("Open Settings", "打开设置") : tr("Allow…", "允许…")) {
					// The first ask shows macOS's own prompt; after that, only System
					// Settings can change it.
					if inputMonitoringGranted || !SpaceKeyMonitor.requestAccess() {
						openPrivacySettings("Privacy_ListenEvent")
					}
					inputMonitoringGranted = SpaceKeyMonitor.isAllowed
				}
				.gazeButton()
				.fixedSize()
			}
		}
	}

	/// Whether the camera has been granted, refreshed when Settings appears or the app becomes active.
	var cameraAccessGranted: Bool {
		cameraGranted
	}

	func openPrivacySettings(_ anchor: String) {
		guard
			let url = URL(
				string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
		else { return }
		NSWorkspace.shared.open(url)
	}

	/// What Gaze asks you to do before it unlocks, on its own tab: it made the old
	/// Security checks group the longest thing in Settings.
	var movementsSection: some View {
		SettingsSection(title: tr("Movements", "动作"),
			info: tr(
				"Movement verification asks for a random action each time. Password and Touch ID remain available on the lock screen.",
				"动作验证每次都会随机要求一个动作。密码和 Touch ID 在锁屏上仍然可用。")) {
			VStack(spacing: 0) {
				SettingRow(
					title: tr("Movements to unlock", "解锁所需动作"),
					detail: tr("Two is safest. One is quicker.", "两个最安全。一个更快。"),
					symbol: "figure.walk.motion"
				) {
					SettingsSegments(title: tr("Movements to unlock", "解锁所需动作"),
						values: Preferences.UnlockMovementCount.allCases,
						selection: $settings.unlockMovementCount,
						width: 210,
						label: \.shortTitle)
				}
				if settings.unlockMovementCount != .none {
					RowDivider()
					VStack(alignment: .leading, spacing: 0) {
						SettingRow(title: tr("Gaze picks from", "Gaze 从中挑选"),
							detail: tr("A different one each time. Keep at least one.", "每次不同。至少保留一个。"),
							symbol: "shuffle"
						) { EmptyView() }
						MovementCards(disabled: $settings.disabledMovements)
							.padding(.horizontal, Theme.rowInset)
							.padding(.top, 2)
							.padding(.bottom, 14)
					}
				}
				RowDivider()
				// One switch, for the movement setting that is chosen. Each setting keeps its own
				// answer, so switching between None, One and Two brings back what was set for it.
				SettingToggle(
					title: tr("Unlock on first match", "首次匹配即解锁"),
					detail: tr("Skip the short steady look before unlocking", "解锁前跳过短暂的稳定注视"),
					symbol: "bolt",
					isOn: Binding(
						get: { _ = settings.instantUnlockRevision; return settings.instantUnlock(for: settings.unlockMovementCount) },
						set: { settings.setInstantUnlock($0, for: settings.unlockMovementCount) }))
				let instant = { _ = settings.instantUnlockRevision; return settings.instantUnlock(for: settings.unlockMovementCount) }()
				if settings.unlockMovementCount == .none {
					StatusLine(kind: .warning,
						message: instant
							? tr(
								"With no movement and Unlock on first match, a good photo or video of you could unlock this Mac. The photo and screen check still runs.",
								"在不要求动作且启用“首次匹配即解锁”时，一张或一段足够好的你的照片或视频就可能解锁这台 Mac。照片和屏幕检查仍会执行。")
							: tr(
								"Without a movement, a good photo or video is more likely to get through. The photo and screen checks still run.",
								"不要求动作时，一张或一段足够好的照片或视频更容易通过。照片和屏幕检查仍会执行。"))
				} else if instant {
					StatusLine(kind: .warning,
						message: tr(
							"Unlock on first match makes a good photo or video of you more likely to get through. The movement is still asked for.",
							"“首次匹配即解锁”会让一张或一段足够好的你的照片或视频更容易通过。动作仍会被要求。"))
				}
			}

			RowDivider()
			SettingRow(
				title: tr("Sensitivity", "灵敏度"),
				detail: tr("Relaxed suits dim rooms", "宽松适合昏暗环境"),
				symbol: "slider.horizontal.3"
			) {
				SettingsSegments(title: tr("Recognition sensitivity", "识别灵敏度"),
					values: Preferences.RecognitionSensitivity.allCases,
					selection: $settings.recognitionSensitivity,
					width: 260,
					label: \.shortTitle)
			}
		}
	}

	var securitySection: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
		SettingsSection(title: tr("Cameras", "摄像头"), footer: SpoofDetector.isAvailable ? nil : tr(
				"The anti-spoof model is missing, so Gaze won't unlock this Mac. Reinstall Gaze to restore it.",
				"缺少防欺骗模型，因此 Gaze 不会解锁这台 Mac。请重新安装 Gaze 以恢复该模型。"),
			info: tr(
				"Choose which checks Gaze requires before unlocking. Movement verification asks for a random action each time. Password and Touch ID remain available on the lock screen.",
				"选择 Gaze 在解锁前要求哪些检查。动作验证每次都会随机要求一个动作。密码和 Touch ID 在锁屏上仍然可用。")) {
		if settings.unlockBackend == .keystroke {
			VStack(spacing: 0) {
				SettingToggle(
					title: tr("Allow USB cameras", "允许 USB 摄像头"),
					detail: tr("For clamshell mode. Each face only unlocks on the camera it was set up with", "用于合盖模式。每个面容只能在它设置时所用的摄像头上解锁"),
					symbol: "web.camera",
					isOn: $settings.allowExternalCamera)
				if settings.allowExternalCamera {
					StatusLine(kind: .warning,
						message: tr(
							"A USB device can pretend to be a camera and replay a video of you. Turn this on only if you use your Mac with the lid closed, then add your face again with that camera.",
							"USB 设备可以伪装成摄像头并回放你的视频。仅当你合上盖子使用 Mac 时才开启此项，然后使用该摄像头重新添加你的面容。"))
				}
			}
		} else {
			SettingToggle(
				title: tr("Only trust the built-in camera", "仅信任内置摄像头"),
				detail: tr("Each face only works on the camera it was set up with", "每个面容只能在它设置时所用的摄像头上使用"),
				symbol: "camera.fill",
				isEnabled: settings.unlockBackend != .keystroke,
				isOn: Binding(get: { settings.unlockBackend == .keystroke || settings.requireBuiltInCamera },
					set: { settings.requireBuiltInCamera = $0 }))
			RowDivider()
			VStack(spacing: 0) {
				SettingToggle(
					title: tr("Allow USB cameras", "允许 USB 摄像头"),
					detail: tr("For clamshell mode. Each face only unlocks on the camera it was set up with", "用于合盖模式。每个面容只能在它设置时所用的摄像头上解锁"),
					symbol: "web.camera",
					isOn: $settings.allowExternalCamera)
				if settings.allowExternalCamera {
					StatusLine(kind: .warning,
						message: tr(
							"A USB device can pretend to be a camera and replay a video of you. Turn this on only if you use your Mac with the lid closed, then add your face again with that camera.",
							"USB 设备可以伪装成摄像头并回放你的视频。仅当你合上盖子使用 Mac 时才开启此项，然后使用该摄像头重新添加你的面容。"))
				}
			}
		}
		}

		SettingsSection(title: tr("When you leave", "离开时")) {
			SettingRow(
				title: tr("Lock when I walk away", "当我离开时锁定"),
				detail: walkAwayDetail,
				symbol: "figure.walk.departure"
			) {
				HStack(spacing: 8) {
					InfoButton(title: tr("How walk-away lock checks", "离开锁定如何检查")) {
						Text(
							tr(
								"Opens the camera briefly after \(walkAwayWait) without keyboard or pointer input. Any face found counts as someone there, and the check ends.",
								"在键盘或指针输入停止 \(walkAwayWait)后短暂打开相机。只要发现任何面容，就视为有人在，检查随即结束。")
						)
						Text(
							tr(
								"While input stays idle, it checks again after another \(walkAwayWait). Any input starts the wait again.",
								"在输入持续空闲时，会在再过 \(walkAwayWait)后再次检查。任何输入都会重新开始等待。")
						)
						Text(
							tr(
								"Locks after four seconds of fresh no-face evidence. When an app keeps the display awake, checks pause.",
								"在持续四秒未发现面容后锁定。当某个应用让显示器保持唤醒时，检查会暂停。")
						)
						Text(
							tr(
								"Needs Camera and Accessibility access. If the camera cannot confirm absence, Gaze leaves the Mac unlocked. You can still lock it yourself.",
								"需要相机和“辅助功能”权限。如果相机无法确认你不在，Gaze 会让 Mac 保持解锁。你仍然可以自己锁定它。")
						)
					}
					Toggle(tr("Lock when I walk away", "当我离开时锁定"), isOn: walkAwayBinding)
						.labelsHidden()
						.accessibilityLabel(tr("Lock when I walk away", "当我离开时锁定"))
						.accessibilityHint(walkAwayDetail)
						.toggleStyle(.switch)
						.controlSize(.small)
				}
			}
			if settings.walkAwayLock {
				RowDivider(inset: 0)
				NotchAdjustmentRow(title: tr("Wait", "等待"), value: $settings.walkAwayDelay,
					range: Preferences.walkAwayDelayRange, step: Preferences.walkAwayDelayStep) { tr("\(Int($0)) s", "\(Int($0)) 秒") }
			}
			if settings.walkAwayLock && walkAwayNeedsAttention {
				RowDivider(inset: 0)
				walkAwayNotice
			}
		}

		SettingsSection(title: tr("Approvals", "批准"),
			footer: BiometricGate.isAvailable ? nil : tr("This Mac has no Touch ID sensor.", "这台 Mac 没有 Touch ID 传感器。")) {
		if BiometricGate.isAvailable {
			// Titled by what the switch actually gates: `BiometricGate.authorize()`
			// (remove-enrolment, store/revoke password) honours it; `require()`
			// (adding a face, trusting an autofill app) always prompts regardless.
			// No-sensor Macs hide the row outright — a switch that can never fire
			// is not a setting — with the footer below saying why.
			SettingToggle(
				title: tr("Ask before removing a face or changing the stored password", "移除面容或更改已存储的密码前先询问"),
				detail: tr("Adding a face always asks, even when this is off.", "添加面容时总会询问，即使此项已关闭。"),
				// Pink because Apple's own Touch ID icon is pink, not because a fifth hue
				// was needed. Every tint in this window now points at a System Settings row
				// that uses the same one.
				symbol: "touchid",
				isEnabled: BiometricGate.isAvailable,
				isOn: bind(\.touchIDFallback))
			RowDivider()
		}

			SettingToggle(
				title: tr("Approve admin prompts with your face", "用面容批准管理员提示"),
				detail: tr(
					"When macOS asks for your password to make a change, Gaze fills it in after a face check.\nApproving gives that app full control of your Mac. Gaze never fills prompts for scripts or Terminal.",
					"当 macOS 要求输入密码以进行更改时，Gaze 会在面容验证后代为填入。\n批准即表示授予该应用对这台 Mac 的完全控制权。Gaze 从不为脚本或终端填入提示。"),
				symbol: "lock.shield",
				isOn: Binding(
					get: { settings.approveAdminPrompts },
					set: { on in
						guard on else { settings.approveAdminPrompts = false; return }
						// Turning it on always asks: it lets a face approve system changes.
						Task { @MainActor in
							if await BiometricGate.require(.approveAdminPrompts) { settings.approveAdminPrompts = true }
						}
					}))

			RowDivider()
			SettingToggle(
				title: tr("Approve sudo with your face", "用面容批准 sudo"),
				detail: sudoInstalled
					? tr("In Terminal, Gaze shows the command and asks for your face.", "在终端中，Gaze 会显示该命令并请你用面容确认。")
					: tr("In Terminal, Gaze shows the command and asks for your face. Needs your password once to install.", "在终端中，Gaze 会显示该命令并请你用面容确认。安装时需要输入一次你的密码。"),
				symbol: "terminal",
				isOn: Binding(
					get: { sudoInstalled },
					set: { on in
						Task { @MainActor in
							if on { guard await BiometricGate.require(.approveSudo) else { return } }
							do {
								if on { try await SudoApproval.install() } else { try await SudoApproval.uninstall() }
								sudoError = nil
							} catch SudoApprovalError.cancelled {
								sudoError = nil
							} catch {
								sudoError =
									(on
										? tr("Couldn’t turn on sudo approval. ", "无法开启 sudo 批准。")
										: tr("Couldn’t turn off sudo approval. ", "无法关闭 sudo 批准。"))
									+ error.localizedDescription
							}
							sudoInstalled = SudoApproval.isInstalled
						}
					}))
			if let sudoError {
				StatusLine(kind: .error, message: sudoError)
			}
		}
		}
	}

	var walkAwayWait: String { tr("\(Int(settings.walkAwayDelay)) seconds", "\(Int(settings.walkAwayDelay)) 秒") }

	var walkAwayDetail: String {
		tr("Checks for absence after \(walkAwayWait) without input", "在 \(walkAwayWait)无输入后检查你是否不在")
	}

	var inputMonitoringDetail: String {
		guard settings.autoScanTriggers.contains(.space) else {
			return inputMonitoringGranted
				? tr("Allowed. Turn on “On Space” in Unlock to use it.", "已允许。在“解锁”中开启“按空格键时”即可使用。")
				: tr("Optional. Turn on “On Space” in Unlock to use it.", "可选。在“解锁”中开启“按空格键时”即可使用。")
		}
		return inputMonitoringGranted
			? tr("Allowed. Press Space on the lock screen to try again.", "已允许。在锁屏上按空格键即可重试。")
			: tr("Optional. Lets you press Space on the lock screen to try again.", "可选。让你可以在锁屏上按空格键重试。")
	}

	// MARK: - Behaviour
}

/// The movements Gaze may ask for, each a card showing the mark doing it.
///
/// Click one to turn it on or off. The last one on stays on, so there is always something to
/// ask for.
struct MovementCards: View {
	@Binding var disabled: Set<String>

	private struct Movement: Identifiable {
		let id: String
		let title: String
		let detail: String
		let icon: String
		let phase: NotchCapsuleModel.Phase
	}

	/// Computed rather than stored: `tr` reads the current language, so a stored array would
	/// keep the labels of whichever language was active first.
	private var movements: [Movement] {
		func pose(_ symbol: String, _ x: CGFloat, _ y: CGFloat) -> NotchCapsuleModel.Phase {
			.challenge(prompt: "", symbol: symbol, hintX: x, hintY: y, pulses: true)
		}
		return [
			Movement(id: "turn", title: tr("Turn", "转头"), detail: tr("Turn your head left or right", "向左或向右转头"),
				icon: "arrow.left.arrow.right", phase: pose(LivenessChallenge.Action.turnLeft.symbol, -1, 0)),
			Movement(id: "nod", title: tr("Nod", "点头"), detail: tr("Nod your head", "点头"),
				icon: "arrow.up.arrow.down", phase: pose(LivenessChallenge.Action.nod.symbol, 0, 1)),
			Movement(id: "blink", title: tr("Blink", "眨眼"), detail: tr("Blink", "眨眼"),
				icon: "eye", phase: pose(LivenessChallenge.Action.blink.symbol, 0, 0)),
			Movement(id: "openMouth", title: tr("Open mouth", "张嘴"), detail: tr("Open your mouth", "张嘴"),
				icon: "mouth", phase: pose(LivenessChallenge.Action.openMouth.symbol, 0, 0)),
			Movement(id: "followLight", title: tr("Follow the light", "跟随光点"),
				detail: tr("Follow a light on the screen with your eyes. Works best close to the screen.",
					"用眼睛跟随屏幕上移动的光点。靠近屏幕时效果最好。"),
				icon: "light.max", phase: pose(LivenessChallenge.Action.lookRight.symbol, 1, 0)),
		]
	}

	var body: some View {
		let all = movements
		HStack(spacing: 8) { ForEach(all) { card($0, of: all.count) } }
	}

	private func card(_ movement: Movement, of total: Int) -> some View {
		let isOn = !disabled.contains(movement.id)
		let isLast = isOn && total - disabled.count == 1
		return Button {
			if !isOn { disabled.remove(movement.id) } else if !isLast { disabled.insert(movement.id) }
		} label: {
			MovementCard(title: movement.title, icon: movement.icon, phase: movement.phase, isOn: isOn)
		}
		.buttonStyle(MovementCardButton())
		.help(isLast ? tr("At least one movement stays on", "至少会保留一个动作") : movement.detail)
		.accessibilityLabel(movement.title)
		.accessibilityHint(movement.detail)
		.accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
	}
}

struct MovementCard: View {
	let title: String
	let icon: String
	let phase: NotchCapsuleModel.Phase
	let isOn: Bool
	@State private var hovering = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
		VStack(spacing: 6) {
			// It plays for the ones that are on, and for whichever the pointer is over.
			NativeMovementMark(phase: phase, colour: .blue, active: (isOn || hovering) && !reduceMotion)
				.frame(width: 32, height: 32)
				.saturation(isOn ? 1 : 0)
				.opacity(isOn ? 1 : 0.42)
				.accessibilityHidden(true)
			Text(title)
				.font(.system(size: 12, weight: .semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.foregroundStyle(.white.opacity(isOn ? 1 : 0.5))
		}
		.padding(.horizontal, 6)
		.frame(maxWidth: .infinity)
		.frame(height: 78)
		// Dark in both looks: the mark is drawn to sit on black, like the panel it comes from.
		.background(shape.fill(Color(white: hovering ? 0.15 : 0.11)))
		.overlay {
			shape.strokeBorder(isOn ? AnyShapeStyle(.tint.opacity(0.85)) : AnyShapeStyle(.white.opacity(0.07)), lineWidth: isOn ? 1.5 : 1)
		}
		.contentShape(shape)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
		.onHover { hovering = $0 }
	}
}

struct MovementCardButton: ButtonStyle {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
			.animation(reduceMotion ? nil : Theme.Motion.quick, value: configuration.isPressed)
	}
}
