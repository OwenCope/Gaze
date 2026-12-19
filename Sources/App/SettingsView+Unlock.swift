import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
	/// Where things stand, in one row: Gaze, one line, and the fix when there is one.
	var hero: some View {
		SettingsSection {
			HStack(spacing: 14) {
				GazeTile(symbol: heroBadge.symbol, tint: heroBadge.tint, moves: true)

				VStack(alignment: .leading, spacing: 2) {
					Text(heroTitle)
						.font(Typography.heroTitle)
						.foregroundStyle(Theme.label)
						.accessibilityAddTraits(.isHeader)
					Text(heroDetail)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 12)
				heroAction
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 14)
		}
	}

	/// The title's state as a tile: the face in blue or grey, or the thing to fix.
	var heroBadge: (symbol: String?, tint: Color?) {
		if lockout.isLockedOut { return ("lock.fill", Theme.danger) }
		if !store.isEnrolled { return (nil, Theme.secondaryLabel) }
		if settings.isPaused { return ("pause.fill", Theme.secondaryLabel) }
		if !cameraGranted { return ("exclamationmark", Theme.warning) }
		if !PasswordReplaySafety.isEnabled || settings.unlockBackend == .none { return (nil, Theme.secondaryLabel) }
		if readinessProblem != nil { return ("exclamationmark", Theme.warning) }
		return (nil, nil)
	}

	/// The one thing to do next, in the order the title reports it. Nothing when all is well.
	@ViewBuilder var heroAction: some View {
		if !store.isEnrolled {
			Button {
				SetupRequest.beginOnboarding()
				AppActivation.bringToFront()
				openWindow(id: "enrollment")
			} label: {
				Text(tr("Add my face", "录入我的面容"))
			}
			.gazeButton(.primary)
			.fixedSize()
			.disabled(!store.canAddFace)
			.help(
				store.canAddFace
					? tr("Add your face to unlock this Mac", "添加你的面容以解锁这台 Mac")
					: tr("Remove an enrolled face before adding another", "请先移除一个已录入的面容，再添加新的面容"))
		} else if settings.isPaused {
			Button { settings.resume() } label: {
				Text(tr("Resume Gaze", "恢复 Gaze"))
			}
			.gazeButton(.primary)
			.fixedSize()
		} else if !cameraGranted {
			Button { revealSettingsSection("permissionsSection") } label: {
				Text(tr("Review permissions", "查看权限"))
			}
			.gazeButton(.primary)
			.fixedSize()
		} else if PasswordReplaySafety.isEnabled, settings.unlockBackend != .none, readinessProblem != nil {
			Button {
				revealSettingsSection(accessibilityGranted ? "unlockSection" : "permissionsSection")
			} label: {
				Text(tr("Review setup", "查看设置"))
			}
			.gazeButton(.primary)
			.fixedSize()
		}
	}

	var heroTitle: String {
		if lockout.isLockedOut { return tr("Gaze is locked out", "Gaze 已被锁定") }
		if !store.isEnrolled { return tr("Set up Gaze", "设置 Gaze") }
		if settings.isPaused { return tr("Gaze is paused", "Gaze 已暂停") }
		if !cameraGranted { return tr("Camera access needed", "需要相机权限") }
		if !PasswordReplaySafety.isEnabled { return tr("Mac unlocking is off", "Mac 解锁已关闭") }
		if settings.unlockBackend == .none { return tr("Recognition only", "仅识别") }
		if readinessProblem != nil { return tr("Unlock needs attention", "解锁需要处理") }
		return tr("Gaze is ready", "Gaze 已就绪")
	}

	var heroDetail: String {
		if lockout.isLockedOut {
			return tr(
				"Enter your account password below to enable Gaze again.",
				"在下方输入你的账户密码，以重新启用 Gaze。")
		}
		if store.isCorrupted {
			return tr(
				"Your enrolled face couldn’t be read. Enroll it again.",
				"无法读取你已录入的面容。请重新录入。")
		}
		if !store.isEnrolled { return tr("Look at your Mac to unlock it with your face.", "看一眼 Mac 即可用面容解锁。") }
		if settings.isPaused, let until = settings.pausedUntil {
			return tr(
				"Face recognition resumes at \(until.formatted(date: .omitted, time: .shortened)). You can resume it sooner here.",
				"面容识别将于 \(until.formatted(date: .omitted, time: .shortened)) 恢复。你也可以在这里提前恢复。")
		}
		if !cameraGranted { return tr("Allow the camera so Gaze can recognise you.", "允许访问相机，Gaze 才能识别你。") }
		if !PasswordReplaySafety.isEnabled {
			return tr(
				"Enable Unlock my Mac to use face verification. Your password and Touch ID remain available.",
				"启用“解锁我的 Mac”以使用面容验证。你的密码和 Touch ID 仍然可用。")
		}
		if settings.unlockBackend == .none {
			return tr(
				"Try Test Recognition below. Nothing runs on the lock screen in this mode.",
				"请在下方试用“测试识别”。此模式下锁屏上不会运行任何东西。")
		}
		if let problem = readinessProblem { return problem.message }
		return store.faces.count == 1
			? tr("Your face can unlock this Mac.", "你的面容可以解锁这台 Mac。")
			: tr("Your enrolled faces can unlock this Mac.", "你已录入的面容可以解锁这台 Mac。")
	}

	/// The enrolled faces, one row each.
	///
	/// A list rather than a single "Remove enrolled face" button, because there can
	/// be several now. The line under "Add a face" is the important part: every face
	/// here opens *this* account with *this* password, so a second face is not a second
	/// user, it is giving somebody your login. That has to be said where faces are added,
	/// not buried in a document nobody opens.
	var manageSection: some View {
		SettingsSection(
			title: store.faces.count == 1
				? tr("Enrolled face", "已录入的面容")
				: tr("Enrolled faces", "已录入的面容"),
			footer: manageFooter
		) {
			ForEach(Array(store.faces.enumerated()), id: \.element.id) { index, face in
				if index > 0 { RowDivider() }
				// Touched so the row redraws when a picture is chosen: portraits live on
				// disk rather than on `face`, and `portrait(for:)` observes nothing.
				let _ = store.portraitRevision
				FaceRow(
					face: face,
					portrait: store.portrait(for: face.id),
					isEnabled: Binding(
						get: { store.faces.first(where: { $0.id == face.id })?.isEnabled ?? face.isEnabled },
						set: { enabled in
							Task {
								// Switching off only narrows who can unlock, so it
								// needs no check. Switching on widens it again, so
								// it goes through the same confirmation as removing
								// a face. The store is untouched when the prompt is
								// cancelled, and the switch reads back from the
								// store, so it settles back on its own.
								if enabled {
									guard await BiometricGate.authorize(.removeEnrollment) else { return }
								}
								store.setEnabled(face.id, enabled)
							}
						}),
					rename: { store.rename(face.id, to: $0) },
					setPortrait: { store.setPortrait($0, for: face.id) },
					remove: {
						Task {
							guard await BiometricGate.authorize(.removeEnrollment) else { return }
							store.remove(face.id)
						}
					},
					open: { open(.face(face.id)) })
			}

			if store.canAddFace {
				RowDivider()
				AddFaceRow {
					SetupRequest.begin()
					AppActivation.bringToFront()
					openWindow(id: "enrollment")
				}
			}
		}
	}

	var manageFooter: String {
		var lines: [String] = []
		if !store.faces.isEmpty, !store.anyEnabled {
			lines.append(FaceEnrollmentStore.allFacesOffMessage)
		}
		if store.faces.count > 1 {
			lines.append(
				tr(
					"Any of these faces unlocks this Mac with your password. They are not separate accounts.",
					"这些面容中的任何一个都可以用你的密码解锁这台 Mac。它们并不是各自独立的账户。"))
		}
		if !store.canAddFace {
			lines.append(
				tr(
					"Gaze holds up to \(FaceEnrollmentStore.maximumFaces) faces.",
					"Gaze 最多可保存 \(FaceEnrollmentStore.maximumFaces) 个面容。"))
		}
		if store.embedder.identifier.hasPrefix("landmark") {
			lines.append(
				tr(
					"No recognition model is installed, so Gaze is matching face geometry only. That tells you from a stranger but is much weaker than a trained model.",
					"未安装识别模型，因此 Gaze 仅按面部几何特征进行匹配。这足以把陌生人区分出来，但比训练过的模型弱得多。"))
		}
		return lines.joined(separator: " ")
	}

	// MARK: - Lockout

	var lockoutSection: some View {
		SettingsSection(
			title: tr("Locked out", "已锁定"),
			footer: tr(
				"Gaze is disabled after \(LockoutManager.maxAttempts) failed attempts.",
				"连续 \(LockoutManager.maxAttempts) 次尝试失败后，Gaze 会被禁用。")
		) {
			VStack(spacing: 0) {
				SettingRow(
					title: tr("Account password", "账户密码"),
					symbol: "exclamationmark.lock.fill", symbolTint: Theme.danger
				) {
					HStack(spacing: 6) {
						SettingsField(placeholder: tr("Required", "必填"), text: $lockoutPassword)
							.frame(width: 140)
							.onChange(of: lockoutPassword) { _, value in
								if !value.isEmpty { lockoutError = nil }
							}
						Button(tr("Unlock", "解锁")) { clearLockout() }
							.gazeButton()
							.fixedSize()
							.disabled(lockoutPassword.isEmpty)
					}
				}
				if let lockoutError {
					StatusLine(kind: .error, message: lockoutError)
				}
			}
		}
	}

	var unlockSection: some View {
		SettingsSection(title: tr("Unlocking", "解锁"),
			footer: settings.unlockBackend == .authPlugin ? unlockFooter : nil, info: unlockInfo) {
			SettingToggle(title: tr("Unlock my Mac", "解锁我的 Mac"),
				detail: !PasswordReplaySafety.isEnabled
					? tr("Your Mac stays locked", "你的 Mac 会保持锁定")
					: settings.unlockBackend == .keystroke
						? tr("Use face recognition on the lock screen", "在锁屏上使用面容识别")
						: tr("Your Mac stays locked", "你的 Mac 会保持锁定"),
				isOn: Binding(get: { PasswordReplaySafety.isEnabled && settings.unlockBackend == .keystroke },
					set: { unlockBinding.wrappedValue = $0 ? .keystroke : .none }))
				.disabled(AppServices.isUIReview && !ProductCaptureDemo.isOn)

		if settings.unlockBackend == .keystroke {
			RowDivider()
			passwordRow
		}

		// A password stored under "Unlock my Mac" survives a step down to
		// recognition-only mode: switching modes never touches the vault. Say so
		// where it applies, with the same Change / Revoke actions — reusing them,
		// not re-enabling unlock. Gated on the `hasStoredPassword` state (re-read
		// whenever this window comes forward), never on a vault read at draw time.
		if settings.unlockBackend == .none, hasStoredPassword {
			RowDivider()
			retainedPasswordRow
		}

		RowDivider()
		VStack(alignment: .leading, spacing: 0) {
			SettingRow(
				title: tr("Start a scan automatically", "自动开始扫描"),
				detail: tr("When Gaze looks for your face on the lock screen", "Gaze 何时在锁定屏幕上寻找你的面容"),
				symbol: "eye"
			) { EmptyView() }
			ScanTriggerChoices(selection: $settings.autoScanTriggers)
				// Under the row's words: these rows carry no icon column.
				.padding(.leading, Theme.rowInset)
				.padding(.top, -4)
				.padding(.bottom, 14)
		}

		RowDivider()
		SettingToggle(
			title: tr("Screen light", "屏幕补光"),
			detail: tr("Brighten the screen in low light so the camera can see you", "光线较暗时提高屏幕亮度，让相机看清你"),
			symbol: "sun.max",
			isOn: $settings.screenGlowInDark)

		RowDivider()
		SettingToggle(
			title: tr("Unlock with a mask", "戴口罩解锁"),
			detail: maskUnlockAvailable
				? tr("Unlock while wearing a mask or glasses", "在戴口罩或戴眼镜时解锁")
				: tr("Scan your face again to use this", "重新扫描你的面容以使用此功能"),
			symbol: "facemask.fill",
			isEnabled: maskUnlockAvailable,
			isOn: $settings.unlockWithMask)

		RowDivider()
		SettingRow(
			title: tr("Detection distance", "检测距离"),
			detail: tr("How far away Gaze can recognise you", "Gaze 能在多远识别出你"),
			symbol: "ruler"
		) {
			SettingsChoiceMenu(title: tr("Detection distance", "检测距离"),
				values: Array(DetectionDistance.allCases),
				selection: $settings.detectionDistance) { $0.title }
		}

		if store.isEnrolled {
			RowDivider()
			SettingRow(
				title: tr("Test recognition", "测试面容识别"),
				detail: tr("Check that Gaze knows you, without unlocking anything", "在不解锁任何内容的情况下，检查 Gaze 是否认识你")
			) {
				Button(tr("Test…", "测试…")) {
					AppActivation.bringToFront()
					openWindow(id: "test")
				}
				.gazeButton()
				.fixedSize()
				.accessibilityLabel(tr("Test recognition", "测试面容识别"))
			}
		}

			if let problem = readinessProblem, PasswordReplaySafety.isEnabled || settings.unlockBackend == .authPlugin {
				RowDivider(inset: 0)
				StatusLine(kind: problem.kind, message: problem.message)
			}
		}
	}

	// MARK: - App Lock

	var unlockBinding: Binding<UnlockBackendKind> {
		Binding(
			get: { settings.unlockBackend },
			set: {
				guard !AppServices.isUIReview else { return }
				PasswordReplaySafety.setEnabled($0 == .keystroke)
				settings.unlockBackend = $0
				// Apply immediately rather than at next launch.
				AppServices.shared.startUnlockTrigger()
			})
	}

	/// Whether any switched-on face can unlock with a mask: only faces enrolled
	/// with upper-face prints can.
	var maskUnlockAvailable: Bool {
		store.faces.contains { $0.isEnabled && !$0.upperPrints.isEmpty }
	}

	var unlockInfo: String {
		tr(
			"When enabled, Gaze enters your stored account password after verification. Password and Touch ID remain available. The password is stored on this Mac in recoverable form so Gaze can type it. Turning this off does not delete the stored password; use Revoke to remove it. Use Test Recognition to practice without unlocking anything.",
			"启用后，Gaze 会在验证通过后输入你已存储的账户密码。密码和 Touch ID 仍然可用。密码以可解密的形式存储在这台 Mac 上，以便 Gaze 能够代为输入。关闭此功能不会删除已存储的密码；如需移除，请使用“撤销”。使用“测试识别”可以在不解锁任何内容的情况下练习。")
	}

	var capsuleOutcomeLine: String {
		guard let capsule = NotchCapsuleController.lastBuildOutcome else { return tr("Not built yet", "尚未构建") }
		return capsule.message + " (" + Self.relative.localizedString(for: capsule.at, relativeTo: Date()) + ")"
	}

	/// Explains the selected option, and the plugin's removal when that is what is selected.
	var unlockFooter: String? {
		if settings.unlockBackend == .authPlugin {
			return tr(
				"Legacy authorization is disabled in this source, but existing installations are unchanged. Have an administrator review the installed components and Apple's lock-screen configuration separately.",
				"此源码中已禁用旧版授权，但现有安装保持不变。请让管理员分别检查已安装的组件和 Apple 的锁屏配置。")
		}
		return UnlockBackendKind.selectableCases
			.first { $0 == settings.unlockBackend }?.detail
	}

	/// The readiness line, but only when there is something wrong with it.
	///
	/// A green "Ready." sitting permanently in the window is noise: the state it reports is
	/// the state the user already expects.
	var readinessProblem: (kind: StatusLine.Kind, message: String)? {
		let backend: UnlockBackend =
			switch settings.unlockBackend {
			case .none: NoUnlockBackend()
			case .authPlugin: AuthPluginUnlockBackend()
			case .keystroke: KeystrokeUnlockBackend()
			}

		switch backend.readiness() {
		case .ready: return nil
		case .needsSetup(let message): return (.warning, message)
		case .unavailable(let message): return (.error, message)
		}
	}

	/// Changing the password asks for it here, in a sheet, rather than opening setup's big card.
	/// The same store as before: the same approval first, and macOS checks the password before
	/// anything is saved.
	var passwordSheet: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text(tr("Change your login password", "更改登录密码"))
				.font(.system(size: 15, weight: .semibold))
			Text(tr("Enter the password you use to log in to this Mac. macOS checks it before Gaze saves it.",
				"输入你登录这台 Mac 的密码。Gaze 保存前，macOS 会先验证它。"))
				.font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			SecureField(tr("Mac login password", "Mac 登录密码"), text: $passwordEntry)
				.textFieldStyle(.roundedBorder)
				.controlSize(.large)
				.disabled(isCheckingPassword)
				.onSubmit { changePassword() }
			if let passwordError {
				Text(passwordError).font(.caption).foregroundStyle(Theme.danger)
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack {
				Spacer()
				Button(tr("Cancel", "取消")) { showsPasswordSheet = false; passwordEntry = "" }
					.keyboardShortcut(.cancelAction)
				Button(isCheckingPassword ? tr("Checking…", "正在检查…") : tr("Save", "保存")) { changePassword() }
					.keyboardShortcut(.defaultAction)
					.disabled(passwordEntry.isEmpty || isCheckingPassword)
			}
			.controlSize(.large)
		}
		.padding(20)
		.frame(width: 380)
	}

	func changePassword() {
		guard !passwordEntry.isEmpty, !isCheckingPassword else { return }
		isCheckingPassword = true
		Task {
			defer { isCheckingPassword = false }
			guard await BiometricGate.authorize(.storePassword) else { return }
			do {
				if try PasswordVault.store(passwordEntry) {
					passwordEntry = ""
					passwordError = nil
					hasStoredPassword = true
					showsPasswordSheet = false
				} else {
					passwordError = tr("That password didn't match your account.", "该密码与你的账户不匹配。")
					passwordEntry = ""
				}
			} catch {
				passwordError = error.localizedDescription
			}
		}
	}

	var passwordActions: some View {
		GlassMenuButton(title: tr("Manage account password", "管理账户密码")) {
			[
				GlassMenuItem(id: 0, title: tr("Change…", "更改…"), symbol: "key") {
					passwordEntry = ""
					passwordError = nil
					showsPasswordSheet = true
				},
				GlassMenuItem(id: 1, title: tr("Revoke", "撤销"), symbol: "trash", isDestructive: true, startsGroup: true) { revokePassword() },
			]
		} label: {
			SettingsMenuLabel(tr("Manage", "管理"))
		}
		.buttonStyle(.bordered)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.fixedSize()
	}

	/// A stored password kept while recognition-only mode is selected.
	///
	/// Same state and same actions as the stored branch of `passwordRow` (Change
	/// opens the setup screen that verifies before saving; Revoke clears the vault
	/// through the existing `authorize(.storePassword)` path). Nothing here flips
	/// the backend back to keystroke, so automatic unlock stays off.
	var retainedPasswordRow: some View {
		VStack(spacing: 0) {
			SettingRow(
				title: tr("Account password", "账户密码"),
				detail: tr("Stored earlier. Gaze doesn’t use it to unlock in this mode.", "此前已存储。此模式下 Gaze 不会用它来解锁。"),
				symbol: "key.fill"
			) {
				passwordActions
			}
			if let passwordError {
				StatusLine(kind: .error, message: passwordError)
			}
		}
	}

	var passwordRow: some View {
		VStack(spacing: 0) {
			SettingRow(
				title: tr("Account password", "账户密码"),
				detail: hasStoredPassword
					? tr("Saved and encrypted with a Secure Enclave key", "已使用这台 Mac 的安全隔区密钥加密保存")
					: tr("Checked against your account before it's stored", "存储前会与你的账户进行核对"),
				symbol: "key.fill"
			) {
				HStack(spacing: 6) {
					if hasStoredPassword {
						passwordActions
					} else {
						SettingsField(placeholder: tr("Required", "必填"), text: $passwordEntry)
							.frame(width: 140)
						Button(tr("Store", "存储")) { storePassword() }
							.gazeButton()
							.disabled(passwordEntry.isEmpty)
							.fixedSize()
					}

					// The answer where the question gets asked.
					//
					// "How is my password stored?" is the first thing anyone security-minded
					// wants to know, and it was only answered in a file on GitHub. It belongs
					// at the field you type the password into, at the moment you are deciding
					// whether to.
					InfoButton(title: tr("How your password is stored", "你的密码如何存储")) {
						Text(
							tr(
								"It's encrypted with a key generated inside this Mac's Secure Enclave, which never leaves it. Copied to another Mac, the stored file is useless.",
								"它使用这台 Mac 安全隔区内生成的密钥加密，该密钥从不离开安全隔区。即使复制到另一台 Mac，存储的文件也无法使用。")
						)
						Text(
							tr(
								"It is not hashed. The app has to reproduce your exact password in order to type it, so it keeps something it can decrypt. Anything running as your user account could decrypt it too. Your face decides when it gets typed; it isn't part of the encryption.",
								"它没有经过哈希处理。应用必须还原出你的完整密码才能代为输入，因此它保存的是可以解密的内容。以你的用户账户身份运行的任何程序同样可以解密它。你的面容只决定何时输入，并不参与加密。")
						)
						Text(
							tr(
								"\"Just recognise me\" does not use an account password to unlock your Mac. Switching modes does not delete an existing password. Use Revoke and check that removal succeeds; saved autofill passwords are separate.",
								"“仅识别我”不会使用账户密码来解锁你的 Mac。切换模式不会删除已有密码。请使用“撤销”并确认移除成功；已保存的自动填充密码与此无关。")
						)
					}
				}
			}
			if let passwordError {
				StatusLine(kind: .error, message: passwordError)
			}
		}
	}

	// MARK: - Security
}

/// One enrolled face: who it is, whether it unlocks this Mac, and one switch.
///
/// The name is editable in place. Everything else a face can have done to it lives in one
/// menu, so nothing destructive sits in the row waiting to be hit.
struct FaceRow: View {

	let face: FaceEnrollment
	let portrait: NSImage?
	let isEnabled: Binding<Bool>
	let rename: (String) -> Void
	let setPortrait: (NSImage?) -> Void
	let remove: () -> Void
	/// The face's own page.
	var open: (() -> Void)? = nil

	/// The name being typed, committed on Return or when focus leaves.
	///
	/// Bound straight through, every keystroke rewrote the vault and re-encrypted
	/// the whole record, and deleting the last character wrote an empty name that
	/// the store then rejected, so the field could not be cleared to retype.
	@State private var draft: String
	@FocusState private var isEditing: Bool

	init(
		face: FaceEnrollment,
		portrait: NSImage?,
		isEnabled: Binding<Bool>,
		rename: @escaping (String) -> Void,
		setPortrait: @escaping (NSImage?) -> Void,
		remove: @escaping () -> Void,
		open: (() -> Void)? = nil
	) {
		self.face = face
		self.portrait = portrait
		self.isEnabled = isEnabled
		self.rename = rename
		self.setPortrait = setPortrait
		self.remove = remove
		self.open = open
		_draft = State(initialValue: face.name)
	}

	var body: some View {
		HStack(spacing: 12) {
			avatar
			VStack(alignment: .leading, spacing: 2) {
				TextField(tr("Name", "名称"), text: $draft)
					.textFieldStyle(.plain)
					.font(Typography.row)
					.foregroundStyle(face.isEnabled ? Theme.label : Theme.secondaryLabel)
					.lineLimit(1)
					.focused($isEditing)
					.onSubmit(commit)
					.onExitCommand {
						draft = face.name
						isEditing = false
					}
					.accessibilityLabel(tr("Name for \(face.name)", "\(face.name) 的名称"))
					.onChange(of: isEditing) { _, editing in if !editing { commit() } }
					// Someone else's edit (a rename from another window, or the record
					// reloading) should show here rather than being overwritten by a
					// draft the user never touched.
					.onChange(of: face.name) { _, name in if !isEditing { draft = name } }
				Text(face.isEnabled
					? tr("Can unlock this Mac", "可以解锁这台 Mac")
					: tr("Off, can't unlock", "已关闭，无法解锁"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
			}
			GlassMenuButton(title: tr("More for \(face.name)", "\(face.name) 的更多选项"), items: menuItems) {
				Image(systemName: "ellipsis")
					.foregroundStyle(Theme.secondaryLabel)
					.frame(width: 28, height: 24)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.help(tr("Photo, name and removal", "照片、名称和移除"))

			Toggle(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"), isOn: isEnabled)
				.labelsHidden()
				.accessibilityLabel(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"))
				.toggleStyle(.switch)
				.controlSize(.small)
			if let open {
				Button(action: open) {
					Image(systemName: "chevron.forward")
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(Theme.tertiaryLabel)
						.frame(width: 20, height: 28)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(tr("Open \(face.name)", "打开 \(face.name)"))
				.accessibilityLabel(tr("Open \(face.name)", "打开 \(face.name)"))
			}
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
		.contentShape(Rectangle())
		.contextMenu { actions }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(tr("Enrolled face, \(face.name)", "已录入的面容：\(face.name)"))
		.accessibilityAction(named: Text(tr("Remove \(face.name)", "移除 \(face.name)")), remove)
		.accessibilityAction(named: Text(tr("Choose a photo for \(face.name)", "为 \(face.name) 选择照片")), choosePortrait)
	}

	/// A portrait when there is one, initials when there is not: macOS's own fallback for a
	/// person with no picture. A circle, because that is how macOS draws people.
	private var avatar: some View {
		Circle()
			.fill(Theme.surface)
			.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
			.overlay {
				if let portrait {
					Image(nsImage: portrait)
						.resizable()
						.interpolation(.high)
						.aspectRatio(contentMode: .fill)
						.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
						.clipShape(.circle)
				} else {
					Text(initials)
						.font(.system(size: 13, weight: .semibold, design: .rounded))
						.foregroundStyle(Theme.secondaryLabel)
				}
			}
			.opacity(face.isEnabled ? 1 : 0.5)
			.accessibilityHidden(true)
	}

	private func menuItems() -> [GlassMenuItem] {
		var items = [
			GlassMenuItem(id: 0, title: tr("Rename", "重命名"), symbol: "pencil") { isEditing = true },
			GlassMenuItem(id: 1, title: tr("Choose Photo…", "选择照片…"), symbol: "photo", action: choosePortrait),
		]
		if portrait != nil {
			items.append(GlassMenuItem(id: 2, title: tr("Remove Photo", "移除照片"), symbol: "person.crop.circle.badge.minus") { setPortrait(nil) })
		}
		items.append(GlassMenuItem(id: 3, title: tr("Remove Face…", "移除面容…"), symbol: "trash", isDestructive: true, startsGroup: true, action: remove))
		return items
	}

	/// The same actions on a right click, where macOS's own menu is what people expect.
	@ViewBuilder private var actions: some View {
		Button(tr("Rename", "重命名"), systemImage: "pencil") { isEditing = true }
		Button(tr("Choose Photo…", "选择照片…"), systemImage: "photo") { choosePortrait() }
		if portrait != nil {
			Button(tr("Remove Photo", "移除照片"), systemImage: "person.crop.circle.badge.minus") { setPortrait(nil) }
		}
		Divider()
		Button(tr("Remove Face…", "移除面容…"), systemImage: "trash", role: .destructive) { remove() }
	}

	/// Opens the system picker and hands back what was chosen.
	///
	/// `NSOpenPanel` rather than a drop target or a `PhotosPicker`: this is a Mac, the file
	/// is on disk, and the panel is the thing people already know. Restricted to images so
	/// the panel cannot return something the store then has to reject.
	private func choosePortrait() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.image]
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = tr("Choose", "选择")
		panel.message = tr("Pick a photo for \(face.name).", "为 \(face.name) 选择一张照片。")
		guard panel.runModal() == .OK, let url = panel.url,
			let image = NSImage(contentsOf: url)
		else { return }
		setPortrait(image)
	}

	/// One letter, or two when the name has a surname to take one from.
	///
	/// Taken from the committed `face.name` rather than the draft, so it does not flicker
	/// through partial initials while somebody is retyping the name beside it.
	private var initials: String {
		let words = face.name.split(separator: " ").filter { !$0.isEmpty }
		let letters = words.prefix(2).compactMap(\.first)
		guard !letters.isEmpty else { return "?" }
		return String(letters).uppercased()
	}

	private func commit() {
		let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
		// An empty name is a slip, not an instruction. Put the old one back rather
		// than leaving a row with no name in it.
		guard !trimmed.isEmpty else {
			draft = face.name
			return
		}
		guard trimmed != face.name else { return }
		rename(trimmed)
	}
}

enum SettingsAvatar {
	static let size: CGFloat = 34
}

/// The row that starts another enrolment, at the end of the faces it adds to.
struct AddFaceRow: View {
	var action: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			Circle()
				.fill(Theme.surface)
				.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
				.overlay {
					Image(systemName: "plus")
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(Theme.secondaryLabel)
				}
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(tr("Add a face", "添加新面容"))
					.font(Typography.row)
					.foregroundStyle(Theme.label)
				Text(tr("Anyone you add unlocks this Mac as you", "你添加的人会以你的身份解锁这台 Mac"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 8)
			Button(tr("Add…", "添加…"), action: action)
				.gazeButton()
				.environment(\.settingsRowControl, true)
				.fixedSize()
				.accessibilityLabel(tr("Add a face", "添加新面容"))
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
	}
}

/// A row you can two-finger swipe left on the trackpad to reveal Remove, like Mail and
/// Reminders. A short swipe leaves Remove showing; a long one removes straight away.
///
/// Settings rows sit in a plain stack rather than a `List`, which is where SwiftUI's own
/// swipe actions live, so this reads the trackpad's scroll events itself: only horizontal
/// swipes that start over the row are taken; vertical scrolling passes through untouched.
struct TrackpadSwipeToRemove<Content: View>: View {
	let onRemove: () -> Void
	@ViewBuilder let content: Content

	@State private var offset: CGFloat = 0
	@State private var hovering = false
	@State private var tracking = false
	/// The flick that follows a swipe belongs to the swipe, not to the page.
	@State private var swallowMomentum = false
	@State private var monitor: Any?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private static var reveal: CGFloat { 88 }
	private static var removeDistance: CGFloat { 200 }

	var body: some View {
		content
			.offset(x: offset)
			.frame(maxWidth: .infinity)
			// Behind the row, so revealing it never changes the row's height. The label
			// keeps its natural width and is clipped by the red area as it opens, the way
			// Mail's is; letting it shrink wrapped "Remove" into a column of letters.
			.background(alignment: .trailing) {
				if offset < 0 {
					ZStack(alignment: .leading) {
						Theme.danger
						Text(tr("Remove", "移除"))
							.font(.system(size: 13, weight: .semibold))
							.foregroundStyle(.white)
							.lineLimit(1)
							.fixedSize()
							.padding(.leading, 22)
							.opacity(min(1, Double(-offset / 60)))
					}
					.frame(width: -offset)
					.clipped()
					.contentShape(Rectangle())
					.onTapGesture {
						settle(to: 0)
						onRemove()
					}
					.accessibilityHidden(true)
				}
			}
			.clipped()
			.onHover { inside in
				if inside != hovering { PageSwipe.rowsUnderPointer = max(0, PageSwipe.rowsUnderPointer + (inside ? 1 : -1)) }
				hovering = inside
				if !inside, !tracking, offset != 0 { settle(to: 0) }
			}
			.onAppear { install() }
			.onDisappear {
				// Gone from under the pointer: give back the count it held.
				PageSwipe.rowsUnderPointer = max(0, PageSwipe.rowsUnderPointer - (hovering ? 1 : 0))
				hovering = false
				uninstall()
			}
	}

	private func settle(to value: CGFloat) {
		withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { offset = value }
	}

	private func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
			// Trackpad gestures have phases; a mouse wheel doesn't, and is left alone.
			if event.phase == .began {
				tracking = hovering && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
			}
			if !event.momentumPhase.isEmpty {
				guard swallowMomentum else { return event }
				if event.momentumPhase == .ended { swallowMomentum = false }
				return nil
			}
			guard tracking else { return event }
			let wasPast = offset <= -Self.removeDistance
			offset = min(0, max(-Self.removeDistance - 40, offset + event.scrollingDeltaX))
			// A tap under the fingers as the swipe crosses into "remove", like Mail.
			if wasPast != (offset <= -Self.removeDistance) {
				NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
			}
			if event.phase == .ended || event.phase == .cancelled {
				tracking = false
				swallowMomentum = true
				if offset <= -Self.removeDistance {
					settle(to: 0)
					onRemove()
				} else {
					settle(to: offset < -Self.reveal / 2 ? -Self.reveal : 0)
				}
			}
			return nil
		}
	}

	private func uninstall() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
	}
}
