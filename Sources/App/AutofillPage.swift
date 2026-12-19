import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Autofill page, a stage like App Lock's: this Mac's desktop behind, the switch at the top,
/// and the passwords in a pane of glass, as rows like every other page's.
///
/// The passwords are locked until Touch ID or the password has been given on this visit, as in
/// Apple's Passwords: the icon with its badge, one line, and the system's sheet up straight away.
/// Leaving the page, closing the window or switching to another app locks them again.
struct AutofillPage: View {
	@ObservedObject var vault: AutofillVault
	var sidebarShown: Bool
	/// False while this page is only the one beside it, coming in under a swipe: it must not
	/// ask for Touch ID until it is the page.
	var isCurrent = true
	/// Opens a login as a page of its own; without it, a login opens in a sheet.
	var openLogin: ((AutofillLogin) -> Void)? = nil

	@ObservedObject private var icons = AutofillIcons.shared
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	/// The app's own look, read here outside the page's forced dark, so the big icon is the one
	/// the sidebar shows.
	@Environment(\.colorScheme) private var appScheme
	/// Open on this visit: shared with the login pages, so going into one and back doesn't ask again.
	private var unlocked: Bool {
		get { AutofillSession.shared.unlocked }
		nonmutating set { AutofillSession.shared.unlocked = newValue }
	}
	/// The system's sheet is up, so a second press or a reappearing page doesn't stack another.
	@State private var asking = false
	@State private var enabled = Preferences.shared.autofillEnabled
	@State private var query = ""
	@State private var shown: AutofillLogin?
	@State private var draft: AutofillDraft?
	@State private var showsImport = false
	@State private var confirmsDeleteAll = false
	@State private var pendingDelete: AutofillLogin?
	@State private var failure: String?

	var body: some View {
		ZStack {
			AboutDesk(blur: SettingsView.stageBlur, dim: 0.04)
			LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .clear, location: 0.3),
				.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.3), location: 1)],
				startPoint: .top, endPoint: .bottom)
				.allowsHitTesting(false)
			VStack(spacing: 0) {
				header
					.padding(.top, sidebarShown ? 22 : 62)
					.padding(.horizontal, SettingsView.edgeGap + 16)
				// Locked, Apple's locked page; open, the list takes the page; empty, its panel sits
				// in the middle of it.
				if listOpen && !unlocked {
					Spacer(minLength: 14)
					locked
					Spacer(minLength: 14)
				} else if listOpen {
					panel
						.padding(.top, 14)
						.padding(.horizontal, SettingsView.edgeGap)
						// Down into the page's foot rather than stopping short of it: the list runs
						// on under the edge, and the page's own corners finish it there.
						.padding(.bottom, -(SettingsView.edgeGap + SettingsView.concentricRadius))
				} else {
					Spacer(minLength: 14)
					panel
						.frame(maxWidth: 560)
						.padding(.horizontal, SettingsView.edgeGap)
					Spacer(minLength: 14)
				}
			}
			.padding(.bottom, SettingsView.edgeGap)
		}
		.environment(\.colorScheme, .dark)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.animation(reduceMotion ? nil : .smooth(duration: 0.35), value: unlocked)
		.animation(reduceMotion ? nil : .smooth(duration: 0.3), value: vault.logins)
		.sheet(item: $shown) { login in
			AutofillLoginSheet(vault: vault, login: login, edit: { secret in
				shown = nil
				draft = AutofillDraft(login: login, secret: secret)
			}, deleted: { shown = nil })
		}
		.sheet(item: $draft) { item in
			AutofillEditor(draft: item) { saved, newSecret in
				do {
					try vault.save(saved, secret: newSecret)
					draft = nil
					icons.fetchMissing(for: vault.logins)
				} catch { failure = error.localizedDescription }
			} cancel: { draft = nil }
		}
		.sheet(isPresented: $showsImport) {
			AutofillImportSheet(vault: vault) {
				showsImport = false
				icons.fetchMissing(for: vault.logins)
			}
		}
		.confirmationDialog(tr("Delete this password?", "删除这个密码？"), isPresented: Binding(
			get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { login in
			Button(tr("Delete \(login.displayTitle)", "删除 \(login.displayTitle)"), role: .destructive) {
				try? vault.delete(login.id)
				icons.prune(keeping: vault.logins)
			}
		} message: { _ in
			Text(tr("It’s removed from Gaze for good. Your account on the website stays as it is.", "它会从 Gaze 中永久移除。你在网站上的账户保持不变。"))
		}
		.confirmationDialog(tr("Delete all your passwords?", "删除你的所有密码？"), isPresented: $confirmsDeleteAll) {
			Button(tr("Delete All \(vault.logins.count)", "全部删除 \(vault.logins.count) 个"), role: .destructive) { deleteAll() }
		} message: {
			Text(tr("Every password, code and note saved in Gaze is removed for good.", "Gaze 中存储的所有密码、验证码和备注都会被永久移除。"))
		}
		.alert(tr("Something went wrong", "出现问题"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
			Button(tr("OK", "好")) { failure = nil }
		} message: { Text(failure ?? "") }
		.onAppear {
			icons.fetchMissing(for: vault.logins)
		}
		// Hosted in Settings with login pages, Settings decides when the passwords lock: going
		// into a login is not leaving.
		.onDisappear { if openLogin == nil { lock() } }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in lock() }
	}

	// MARK: - Header

	private var header: some View {
		HStack(alignment: .center, spacing: 16) {
			VStack(alignment: .leading, spacing: 3) {
				Text(enabled ? tr("Autofill is on", "自动填充已开启") : tr("Autofill is off", "自动填充已关闭"))
					.font(.title2.weight(.bold))
					.foregroundStyle(.white)
					.contentTransition(.opacity)
					.accessibilityAddTraits(.isHeader)
				Text(summary)
					.font(Typography.detail)
					.foregroundStyle(.white.opacity(0.8))
					.fixedSize(horizontal: false, vertical: true)
			}
			.shadow(color: .black.opacity(0.25), radius: 6, y: 1)
			Spacer(minLength: 8)
			Toggle(tr("Autofill", "自动填充"), isOn: Binding(get: { enabled }, set: { setEnabled($0) }))
				.toggleStyle(.switch)
				.controlSize(.large)
				.labelsHidden()
				.accessibilityLabel(tr("Fill passwords in your browser", "在浏览器中填充密码"))
		}
	}

	private var summary: String {
		let count = vault.logins.count
		guard count > 0 else {
			return tr("Your passwords and codes, filled once Gaze sees it’s you", "你的密码和验证码，Gaze 认出你后即可填充")
		}
		let saved = count == 1 ? tr("1 password", "1 个密码") : tr("\(count) passwords", "\(count) 个密码")
		return enabled
			? tr("\(saved), filled in your browser when Gaze sees you", "\(saved)，Gaze 认出你后在浏览器中填充")
			: tr("\(saved), kept sealed on this Mac", "\(saved)，加密保存在这台 Mac 上")
	}

	// MARK: - Locked

	/// Apple's Passwords when it is locked: the app's icon with a Touch ID badge, what is locked,
	/// how to open it, and one button for the password.
	private var locked: some View {
		VStack(spacing: 0) {
			PaneArtwork(pane: .autofill, dark: appScheme == .dark, side: 72)
				.overlay(alignment: .bottomTrailing) {
					Image(systemName: BiometricGate.isAvailable ? "touchid" : "lock.fill")
						.font(.system(size: 21, weight: .regular))
						.foregroundStyle(Color(red: 1, green: 0.22, blue: 0.37))
						.frame(width: 34, height: 34)
						.background(Circle().fill(.white))
						.shadow(color: .black.opacity(0.18), radius: 3, y: 1)
						.offset(x: 9, y: 9)
						.accessibilityHidden(true)
				}
			Text(tr("Passwords Are Locked", "密码已锁定"))
				.font(.title.weight(.bold))
				.padding(.top, 22)
				.accessibilityAddTraits(.isHeader)
			Text(BiometricGate.isAvailable
				? tr("Touch ID or enter your password to continue.", "使用触控 ID 或输入密码以继续。")
				: tr("Enter your password to continue.", "输入密码以继续。"))
				.font(.system(size: 15))
				.foregroundStyle(.white.opacity(0.82))
				.multilineTextAlignment(.center)
				.padding(.top, 6)
			Button { unlock() } label: {
				Text(tr("Unlock", "解锁")).frame(minWidth: 180)
			}
				.gazeButton(size: .large)
				.disabled(asking)
				.padding(.top, 24)
		}
		.foregroundStyle(.white)
		.shadow(color: .black.opacity(0.25), radius: 6, y: 1)
		.padding(.horizontal, 24)
		.transition(.opacity)
	}

	/// Opening the page asks straight away, as Passwords does, when there is something to show.
	private func askOnOpen() {
		guard listOpen, !unlocked else { return }
		unlock()
	}

	private func unlock() {
		guard !asking, !unlocked else { return }
		asking = true
		Task {
			defer { asking = false }
			if await BiometricGate.require(.openPasswords) { unlocked = true }
		}
	}

	// MARK: - Panel

	private var panelShape: RoundedRectangle {
		RoundedRectangle(cornerRadius: SettingsView.concentricRadius, style: .continuous)
	}

	private var listOpen: Bool { !vault.logins.isEmpty && vault.loadFailure == nil }

	@ViewBuilder private var panel: some View {
		Group {
			if let problem = vault.loadFailure {
				SettingRow(title: tr("Your passwords won’t open", "无法打开你的密码"), detail: problem, symbol: "exclamationmark.lock") { EmptyView() }
			} else if vault.logins.isEmpty {
				VStack(spacing: 0) {
					importRow
					RowDivider()
					SettingRow(title: tr("Add a password", "添加密码"),
						detail: tr("With its website, and a verification code if the site uses one", "包括网站，以及网站使用的验证码")) {
						Button(tr("Add…", "添加…")) { draft = .new() }.gazeButton().fixedSize()
					}
					RowDivider()
					browserRow
					RowDivider()
					applePromptsRow
				}
			} else {
				list
			}
		}
		.frame(maxWidth: .infinity, maxHeight: listOpen ? .infinity : nil)
		.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
	}

	private var importRow: some View {
		SettingRow(title: tr("Import passwords", "导入密码"),
			detail: tr("From Apple Passwords, Chrome, 1Password, Bitwarden or Firefox", "来自 Apple 密码、Chrome、1Password、Bitwarden 或 Firefox")) {
			Button(tr("Import…", "导入…")) { showsImport = true }.gazeButton().fixedSize()
		}
	}

	/// Benteltje's approval of Apple's own password prompts (AutoFill, Touch ID fallback,
	/// passkeys): with the passwords, where people look for it, rather than with the approvals.
	private var applePromptsRow: some View {
		SettingToggle(title: tr("Fill Apple’s password prompts", "填写 Apple 的密码提示"),
			detail: tr("AutoFill, Touch ID and passkey prompts in Apple’s apps get your Mac password after a face check. Never a website’s own login.",
				"Apple 应用中的自动填充、Touch ID 和通行密钥提示，会在面容验证后填入你的 Mac 密码。从不填写网站自己的登录框。"),
			isOn: Binding(get: { Preferences.shared.approveAutoFillPrompts }, set: { setApplePrompts($0) }))
	}

	/// Turning it on always asks: it lets a face put the Mac password into Apple's prompts.
	private func setApplePrompts(_ on: Bool) {
		guard on else { Preferences.shared.approveAutoFillPrompts = false; return }
		Task { @MainActor in
			if await BiometricGate.require(.approveAutoFillPrompts) { Preferences.shared.approveAutoFillPrompts = true }
		}
	}

	private var browserRow: some View {
		SettingRow(title: tr("Fill in your browser", "在浏览器中填充"),
			detail: tr("Adds Gaze to Aside, Radian, Chrome and other Chromium browsers", "将 Gaze 添加到 Aside、Radian、Chrome 等 Chromium 浏览器")) {
			Button(tr("Set Up…", "设置…")) { AutofillBrowserSetup.begin() }.gazeButton().fixedSize()
		}
	}

	/// The logins the list shows: the ones with a real picture first, then the letters, each
	/// alphabetically; while searching, the best matches first, pictures first among equals.
	private var filtered: [AutofillLogin] {
		let query = self.query.trimmingCharacters(in: .whitespaces)
		guard !query.isEmpty else {
			let all = vault.sortedLogins
			return all.filter { icons.hasPicture(for: $0) } + all.filter { !icons.hasPicture(for: $0) }
		}
		return vault.sortedLogins
			.map { ($0, $0.relevance(query), icons.hasPicture(for: $0)) }
			.filter { $0.1 > 0 }
			.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : ($0.2 != $1.2 ? $0.2 : false) }
			.map(\.0)
	}

	/// Search and its two actions on one line, then every login as a row.
	private var list: some View {
		VStack(spacing: 0) {
			HStack(spacing: 8) {
				HStack(spacing: 7) {
					Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
					TextField(tr("Search passwords", "搜索密码"), text: $query)
						.textFieldStyle(.plain)
					if !query.isEmpty {
						Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
							.buttonStyle(.plain)
							.foregroundStyle(.white.opacity(0.5))
							.accessibilityLabel(tr("Clear search", "清除搜索"))
					}
				}
				.padding(.horizontal, 12)
				.frame(height: 34)
				.glassEffect(.clear, in: Capsule())
				// The same 34-point glass circle as More beside it, as tall as the search field.
				Button { draft = .new() } label: {
					Image(systemName: "plus")
						.font(.system(size: 14, weight: .semibold))
						.frame(width: 34, height: 34)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.glassEffect(.regular.interactive(), in: Circle())
				.help(tr("Add a password", "添加密码"))
				.accessibilityLabel(tr("Add a password", "添加密码"))
				GlassMenuButton(title: tr("More", "更多")) {
					[
						GlassMenuItem(id: 0, title: tr("Import Passwords…", "导入密码…"), symbol: "square.and.arrow.down") { showsImport = true },
						GlassMenuItem(id: 1, title: tr("Add to Your Browser…", "添加到浏览器…"), symbol: "globe") { AutofillBrowserSetup.begin() },
						GlassMenuItem(id: 3, title: tr("Fill Apple’s Password Prompts", "填写 Apple 的密码提示"), symbol: "key.viewfinder",
							isChosen: Preferences.shared.approveAutoFillPrompts, startsGroup: true) {
							setApplePrompts(!Preferences.shared.approveAutoFillPrompts)
						},
						GlassMenuItem(id: 2, title: tr("Delete All Passwords…", "删除所有密码…"), symbol: "trash", isDestructive: true, startsGroup: true) { confirmsDeleteAll = true },
					]
				} label: {
					Image(systemName: "ellipsis")
						.font(.system(size: 14, weight: .semibold))
						.frame(width: 34, height: 34)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.glassEffect(.regular.interactive(), in: Circle())
			}
			.padding(10)

			ScrollView {
				LazyVStack(spacing: 0) {
					ForEach(Array(filtered.enumerated()), id: \.element.id) { index, login in
						if index > 0 { RowDivider() }
						AutofillLoginRow(login: login, tile: icons.tile(for: login)) {
							whenUnlocked { if let openLogin { openLogin(login) } else { shown = login } }
						}
							.contextMenu {
								Button(tr("Edit…", "编辑…")) { edit(login) }
								Button(tr("Copy Password", "复制密码")) { copySecret(of: login, password: true) }
								Button(tr("Copy User Name", "复制用户名")) { copySecret(of: login, password: false) }
								Divider()
								Button(tr("Delete…", "删除…"), role: .destructive) { whenUnlocked { pendingDelete = login } }
							}
					}
					if filtered.isEmpty {
						Text(tr("Nothing matches “\(query)”", "没有与“\(query)”匹配的项"))
							.font(Typography.detail)
							.foregroundStyle(.white.opacity(0.6))
							.padding(.vertical, 28)
					}
				}
				// The part of the panel below the page's edge, so the last row can still come up into view.
				.padding(.bottom, 6 + SettingsView.edgeGap + SettingsView.concentricRadius)
			}
			.scrollIndicators(.never)
		}
	}

	// MARK: - Actions

	private func edit(_ login: AutofillLogin) {
		whenUnlocked {
			guard let secret = try? vault.secret(for: login.id) else { return }
			draft = AutofillDraft(login: login, secret: secret)
		}
	}

	/// The password is marked concealed, so clipboard managers that honour the mark skip it,
	/// and is cleared after a minute if still there.
	private func copySecret(of login: AutofillLogin, password: Bool) {
		guard password else {
			NSPasteboard.general.clearContents()
			NSPasteboard.general.setString(login.username, forType: .string)
			return
		}
		whenUnlocked { copyPassword(of: login) }
	}

	private func copyPassword(of login: AutofillLogin) {
		let board = NSPasteboard.general
		let password = true
		if password {
			guard let value = try? vault.secret(for: login.id).password, !value.isEmpty else { return }
			board.clearContents()
			board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
			board.setString(value, forType: .string)
			let change = board.changeCount
			DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if board.changeCount == change { board.clearContents() } }
		} else {
			board.clearContents()
			board.setString(login.username, forType: .string)
		}
	}

	/// Runs `action` once Touch ID or the password has been given on this visit, asking first
	/// if it hasn't.
	private func whenUnlocked(_ action: @escaping () -> Void) {
		if unlocked { action(); return }
		Task {
			guard await BiometricGate.require(.openPasswords) else { return }
			unlocked = true
			action()
		}
	}

	private func lock() {
		unlocked = false
		shown = nil
		draft = nil
		query = ""
	}

	private func setEnabled(_ on: Bool) {
		guard on else {
			enabled = false
			Preferences.shared.autofillEnabled = false
			AppServices.shared.syncAutofill()
			return
		}
		// Turning it on lets something outside Gaze ask for a password, so it asks first.
		Task {
			guard await BiometricGate.require(.turnOnAutofill) else { return }
			enabled = true
			Preferences.shared.autofillEnabled = true
			AppServices.shared.syncAutofill()
		}
	}

	private func deleteAll() {
		Task {
			if !unlocked { guard await BiometricGate.require(.openPasswords) else { return } }
			do {
				try vault.deleteAll()
				icons.prune(keeping: [])
			} catch { failure = error.localizedDescription }
		}
	}
}

// MARK: - Rows

/// One login, as a row like any other in Settings: its icon, its name, the account under it.
private struct AutofillLoginRow: View {
	let login: AutofillLogin
	let tile: NSImage
	let open: () -> Void
	@State private var hovering = false

	var body: some View {
		Button(action: open) {
			SettingRow(title: login.displayTitle, detail: login.username.isEmpty ? login.sites.first : login.username, portrait: tile) {
				HStack(spacing: 10) {
					if login.hasCode {
						Image(systemName: "timer")
							.font(.callout)
							.foregroundStyle(.white.opacity(0.55))
							.help(tr("Has a verification code", "有验证码"))
							.accessibilityLabel(tr("Has a verification code", "有验证码"))
					}
					Image(systemName: "chevron.right")
						.font(.callout.weight(.semibold))
						.foregroundStyle(.white.opacity(0.4))
						.accessibilityHidden(true)
				}
			}
			.contentShape(Rectangle())
			.background {
				RoundedRectangle(cornerRadius: SettingsView.concentricRadius - 6, style: .continuous)
					.fill(.white.opacity(hovering ? 0.07 : 0))
					.padding(.horizontal, 6)
			}
		}
		.buttonStyle(.plain)
		.onHover { hovering = $0 }
		.accessibilityHint(tr("Shows the password", "显示密码"))
	}
}

// MARK: - A login

/// One login in a sheet: its account, password and code as rows, its websites and notes, and
/// what can be done with it.
private struct AutofillLoginSheet: View {
	@ObservedObject var vault: AutofillVault
	let login: AutofillLogin
	let edit: (AutofillSecret) -> Void
	let deleted: () -> Void

	@ObservedObject private var icons = AutofillIcons.shared
	@Environment(\.dismiss) private var dismiss
	@State private var secret: AutofillSecret?
	@State private var showsPassword = false
	@State private var copied: String?
	@State private var confirmsDelete = false

	/// The notes' own height, measured, so the box is as tall as they are up to a point.
	@State private var notesHeight: CGFloat = 0

	/// Notes can be long (a page of backup codes): they get a box of their own that grows
	/// with them up to 150 points and scrolls after that, instead of a row that squeezed the
	/// sheet until its rows drew over each other. Selectable, so one code can be copied.
	private func notesSection(_ notes: String) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(tr("Notes", "备注"))
				.font(Typography.row)
				.foregroundStyle(Theme.label)
			ScrollView {
				Text(notes)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading)
					.fixedSize(horizontal: false, vertical: true)
					.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notesHeight = $0 }
			}
			.scrollBounceBehavior(.basedOnSize)
			.frame(height: min(max(notesHeight, 16), 150))
			// More below: the last line fades out rather than being cut through.
			.mask {
				LinearGradient(stops: [.init(color: .black, location: 0),
					.init(color: .black, location: notesHeight > 150 ? 0.84 : 1),
					.init(color: .black.opacity(notesHeight > 150 ? 0 : 1), location: 1)],
					startPoint: .top, endPoint: .bottom)
			}
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			HStack(spacing: 14) {
				Image(nsImage: icons.tile(for: login))
					.resizable()
					.interpolation(.high)
					.frame(width: 52, height: 52)
					.clipShape(.rect(cornerRadius: 12, style: .continuous))
					.shadow(color: .black.opacity(0.18), radius: 6, y: 2)
				VStack(alignment: .leading, spacing: 2) {
					Text(login.displayTitle).font(.title2.weight(.bold)).lineLimit(1)
					if let site = login.sites.first {
						Text(site).font(Typography.detail).foregroundStyle(Theme.secondaryLabel).lineLimit(1)
					}
				}
				Spacer(minLength: 0)
			}

			VStack(spacing: 0) {
				SettingRow(title: tr("User name", "用户名"), detail: login.username.isEmpty ? tr("None", "无") : login.username) {
					if !login.username.isEmpty { copyButton(login.username, id: "user", concealed: false) }
				}
				if login.hasPassword {
					RowDivider()
					SettingRow(title: tr("Password", "密码"),
						detail: showsPassword ? (secret?.password ?? "") : String(repeating: "•", count: 12)) {
						HStack(spacing: 8) {
							Button(showsPassword ? tr("Hide", "隐藏") : tr("Show", "显示")) { showsPassword.toggle() }
								.gazeButton()
								.fixedSize()
							if let password = secret?.password { copyButton(password, id: "password", concealed: true) }
						}
					}
				}
				if let code = secret?.code {
					RowDivider()
					AutofillCodeRow(code: code, copied: copied == "code") { copy($0, id: "code", concealed: true) }
				}
			}
			.background(Theme.dynamic(light: .black.opacity(0.04), dark: .white.opacity(0.06)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

			if login.sites.count > 0 || !(secret?.notes ?? "").isEmpty {
				VStack(spacing: 0) {
					ForEach(Array(login.sites.enumerated()), id: \.offset) { index, site in
						if index > 0 { RowDivider() }
						SettingRow(title: index == 0 ? tr("Website", "网站") : tr("Also on", "也用于"), detail: site) {
							if let url = URL(string: "https://" + site) {
								Link(destination: url) { Image(systemName: "arrow.up.forward.app") }
									.foregroundStyle(Theme.secondaryLabel)
									.accessibilityLabel(tr("Open \(site)", "打开 \(site)"))
							}
						}
					}
					if let notes = secret?.notes, !notes.isEmpty {
						if !login.sites.isEmpty { RowDivider() }
						notesSection(notes)
					}
				}
				.background(Theme.dynamic(light: .black.opacity(0.04), dark: .white.opacity(0.06)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			}

			HStack {
				Button(tr("Delete…", "删除…"), role: .destructive) { confirmsDelete = true }
				Spacer()
				Button(tr("Edit", "编辑")) { if let secret { edit(secret) } }
					.disabled(secret == nil)
				Button(tr("Done", "完成")) { dismiss() }
					.keyboardShortcut(.defaultAction)
			}
			.controlSize(.large)
		}
		.padding(22)
		.frame(width: 460)
		.onAppear { secret = try? vault.secret(for: login.id) }
		.confirmationDialog(tr("Delete this password?", "删除这个密码？"), isPresented: $confirmsDelete) {
			Button(tr("Delete \(login.displayTitle)", "删除 \(login.displayTitle)"), role: .destructive) {
				try? vault.delete(login.id)
				deleted()
			}
		} message: {
			Text(tr("It’s removed from Gaze for good. Your account on the website stays as it is.", "它会从 Gaze 中永久移除。你在网站上的账户保持不变。"))
		}
	}

	private func copyButton(_ value: String, id: String, concealed: Bool) -> some View {
		Button(copied == id ? tr("Copied", "已复制") : tr("Copy", "复制")) { copy(value, id: id, concealed: concealed) }
			.gazeButton()
			.fixedSize()
	}

	/// Passwords and codes are marked concealed, so clipboard managers that honour the mark
	/// skip them, and are cleared after a minute if still there.
	private func copy(_ value: String, id: String, concealed: Bool) {
		let board = NSPasteboard.general
		board.clearContents()
		if concealed { board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
		board.setString(value, forType: .string)
		let change = board.changeCount
		copied = id
		Task {
			try? await Task.sleep(for: .seconds(1.4))
			if copied == id { copied = nil }
		}
		guard concealed else { return }
		DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
			if board.changeCount == change { board.clearContents() }
		}
	}
}

// MARK: - Live code

struct AutofillCodeRow: View {
	let code: OneTimeCode
	let copied: Bool
	let copy: (String) -> Void

	var body: some View {
		TimelineView(.periodic(from: .now, by: 1)) { context in
			let value = code.code(at: context.date)
			let left = code.secondsLeft(at: context.date)
			Button { copy(value) } label: {
				HStack(spacing: 12) {
					VStack(alignment: .leading, spacing: 3) {
						Text(tr("Verification code", "验证码")).font(Typography.row).foregroundStyle(Theme.label)
						Text(Self.spaced(value))
							.font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
							.foregroundStyle(left <= 5 ? Theme.danger : Theme.label)
							.contentTransition(.numericText())
					}
					Spacer()
					if copied {
						Text(tr("Copied", "已复制")).font(.caption.weight(.medium)).foregroundStyle(.tint)
					}
					ZStack {
						Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
						Circle()
							.trim(from: 0, to: CGFloat(left) / CGFloat(code.period))
							.stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
							.rotationEffect(.degrees(-90))
							.animation(.linear(duration: 1), value: left)
						Text("\(left)").font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
							.foregroundStyle(Theme.secondaryLabel)
					}
					.frame(width: 26, height: 26)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 10)
			.help(tr("Copy the code", "复制验证码"))
			.accessibilityLabel(tr("Verification code \(value), \(left) seconds left", "验证码 \(value)，剩余 \(left) 秒"))
		}
	}

	/// `123456` reads as `123 456`.
	static func spaced(_ value: String) -> String {
		let half = value.count / 2
		return String(value.prefix(half)) + " " + String(value.suffix(value.count - half))
	}
}


// MARK: - Editor

struct AutofillDraft: Identifiable {
	let id: UUID
	var isNew: Bool
	var title: String
	var websites: String
	var username: String
	var password: String
	var codeText: String
	var notes: String
	var created: Date
	var importedFrom: String?

	static func new() -> Self {
		Self(id: UUID(), isNew: true, title: "", websites: "", username: "", password: "", codeText: "", notes: "",
			created: Date(), importedFrom: nil)
	}

	init(id: UUID, isNew: Bool, title: String, websites: String, username: String, password: String, codeText: String,
		notes: String, created: Date, importedFrom: String?) {
		self.id = id; self.isNew = isNew; self.title = title; self.websites = websites; self.username = username
		self.password = password; self.codeText = codeText; self.notes = notes; self.created = created
		self.importedFrom = importedFrom
	}

	init(login: AutofillLogin, secret: AutofillSecret) {
		self.init(id: login.id, isNew: false, title: login.title, websites: login.sites.joined(separator: ", "),
			username: login.username, password: secret.password, codeText: secret.code?.link ?? "", notes: secret.notes,
			created: login.created, importedFrom: login.importedFrom)
	}

	var code: OneTimeCode? { codeText.isEmpty ? nil : OneTimeCode(codeText) }
	var codeIsInvalid: Bool { !codeText.trimmingCharacters(in: .whitespaces).isEmpty && code == nil }
	var sites: [String] { websites.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init) }
	var canSave: Bool { !codeIsInvalid && (!password.isEmpty || code != nil || !notes.isEmpty) }
}

struct AutofillEditor: View {
	@State var draft: AutofillDraft
	let save: (AutofillLogin, AutofillSecret) -> Void
	let cancel: () -> Void
	@State private var showsPassword = false

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			Text(draft.isNew ? tr("New password", "新密码") : tr("Edit password", "编辑密码"))
				.font(.title3.weight(.semibold))
			VStack(alignment: .leading, spacing: 12) {
				labelled(tr("Website", "网站")) {
					TextField("example.com", text: $draft.websites)
				}
				labelled(tr("Name", "名称")) {
					TextField(draft.sites.first.map(AutofillLogin.friendlyName(of:)) ?? tr("Optional", "可选"), text: $draft.title)
				}
				labelled(tr("User name", "用户名")) {
					TextField(tr("Email or user name", "电子邮件或用户名"), text: $draft.username)
						.textContentType(.username)
				}
				labelled(tr("Password", "密码")) {
					HStack(spacing: 6) {
						Group {
							if showsPassword {
								TextField(tr("Password", "密码"), text: $draft.password).font(.body.monospaced())
							} else {
								SecureField(tr("Password", "密码"), text: $draft.password)
							}
						}
						Button { showsPassword.toggle() } label: { Image(systemName: showsPassword ? "eye.slash" : "eye") }
							.buttonStyle(.borderless)
							.accessibilityLabel(showsPassword ? tr("Hide password", "隐藏密码") : tr("Show password", "显示密码"))
						Button { draft.password = PasswordGenerator.make(); showsPassword = true } label: {
							Image(systemName: "wand.and.sparkles")
						}
						.buttonStyle(.borderless)
						.help(tr("Make a strong password", "生成高强度密码"))
						.accessibilityLabel(tr("Make a strong password", "生成高强度密码"))
					}
				}
				if !draft.password.isEmpty { strengthHint }
				labelled(tr("Verification code", "验证码")) {
					VStack(alignment: .leading, spacing: 5) {
						TextField(tr("Setup key or otpauth:// link", "设置密钥或 otpauth:// 链接"), text: $draft.codeText)
							.font(.body.monospaced())
						if let code = draft.code {
							TimelineView(.periodic(from: .now, by: 1)) { context in
								Text(tr("Current code: \(code.code(at: context.date))", "当前验证码：\(code.code(at: context.date))"))
									.font(.caption.monospacedDigit())
									.foregroundStyle(.secondary)
							}
						} else if draft.codeIsInvalid {
							Text(tr("That isn’t a setup key. Copy the key or link the site shows when you turn on two-factor sign-in.",
								"这不是设置密钥。请复制网站在你开启双重验证时显示的密钥或链接。"))
								.font(.caption)
								.foregroundStyle(Theme.danger)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
				}
				labelled(tr("Notes", "备注")) {
					TextEditor(text: $draft.notes)
						.font(.body)
						.frame(height: 64)
						.scrollContentBackground(.hidden)
						.padding(4)
						.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
				}
			}
			.textFieldStyle(.roundedBorder)
			.controlSize(.large)

			HStack {
				Spacer()
				Button(tr("Cancel", "取消"), action: cancel)
					.keyboardShortcut(.cancelAction)
				Button(tr("Save", "保存")) { commit() }
					.keyboardShortcut(.defaultAction)
					.disabled(!draft.canSave)
			}
			.controlSize(.large)
		}
		.padding(22)
		.frame(width: 440)
	}

	private var strengthHint: some View {
		let strength = PasswordGenerator.strength(of: draft.password)
		let (text, colour): (String, Color) = switch strength {
		case .weak: (tr("Weak: easy to guess", "弱：容易被猜到"), Theme.danger)
		case .fair: (tr("Fair", "一般"), .orange)
		case .strong: (tr("Strong", "强"), .green)
		}
		return HStack(spacing: 6) {
			Capsule().fill(colour).frame(width: 18, height: 4)
			Text(text).font(.caption).foregroundStyle(.secondary)
		}
		.padding(.leading, 96)
	}

	private func labelled<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 12) {
			Text(title)
				.font(.callout)
				.foregroundStyle(.secondary)
				.frame(width: 84, alignment: .trailing)
			field()
		}
	}

	private func commit() {
		let secret = AutofillSecret(password: draft.password, code: draft.code,
			notes: draft.notes.trimmingCharacters(in: .whitespacesAndNewlines))
		var login = AutofillLogin(id: draft.id, title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
			sites: draft.sites, username: draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
			secret: secret, created: draft.created, importedFrom: draft.importedFrom)
		login.created = draft.created
		save(login, secret)
	}
}

// MARK: - Import

private struct AutofillImportSheet: View {
	@ObservedObject var vault: AutofillVault
	let done: () -> Void

	@State private var result: PasswordImport.Result?
	@State private var file: URL?
	@State private var trashFile = true
	@State private var summary: AutofillVault.ImportSummary?
	@State private var failure: String?
	@State private var working = false

	private struct Source: Identifiable {
		let id: String
		let name: String
		let steps: String
	}

	private let sources = [
		Source(id: "com.apple.Passwords", name: tr("Apple Passwords", "Apple 密码"),
			steps: tr("In Passwords, choose File > Export All Passwords to File.", "在“密码”中，选择“文件”>“将所有密码导出到文件”。")),
		Source(id: "com.google.Chrome", name: "Chrome",
			steps: tr("Open chrome://password-manager/settings and choose Download File.", "打开 chrome://password-manager/settings，然后选择“下载文件”。")),
		Source(id: "org.mozilla.firefox", name: "Firefox",
			steps: tr("Open about:logins, click ⋯ and choose Export Passwords.", "打开 about:logins，点按 ⋯，然后选择“导出密码”。")),
		Source(id: "com.1password.1password", name: "1Password",
			steps: tr("Choose File > Export, pick your account and choose CSV.", "选择“文件”>“导出”，选择你的账户，然后选择 CSV。")),
		Source(id: "com.bitwarden.desktop", name: "Bitwarden",
			steps: tr("Choose File > Export Vault and pick .csv.", "选择“文件”>“导出密码库”，然后选择 .csv。")),
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			if let summary {
				finished(summary)
			} else if let result {
				preview(result)
			} else {
				chooser
			}
		}
		.padding(22)
		.frame(width: 460)
	}

	private var chooser: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text(tr("Import passwords", "导入密码")).font(.title3.weight(.semibold))
			Text(tr("Export your passwords as a CSV file from the app that has them, then choose the file here.",
				"从保存密码的应用中将密码导出为 CSV 文件，然后在这里选择该文件。"))
				.font(Typography.detail).foregroundStyle(.secondary)
				.fixedSize(horizontal: false, vertical: true)
			VStack(spacing: 0) {
				ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
					if index > 0 { Divider().padding(.leading, 50) }
					HStack(alignment: .top, spacing: 12) {
						Image(nsImage: Self.icon(for: source.id))
							.resizable()
							.frame(width: 28, height: 28)
						VStack(alignment: .leading, spacing: 2) {
							Text(source.name).font(.callout.weight(.medium))
							Text(source.steps).font(.caption).foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
						}
						Spacer(minLength: 0)
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 9)
				}
			}
			.background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			if let failure {
				Text(failure).font(.caption).foregroundStyle(Theme.danger)
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack {
				Spacer()
				Button(tr("Cancel", "取消"), action: done).keyboardShortcut(.cancelAction)
				Button(tr("Choose File…", "选择文件…")) { choose() }.keyboardShortcut(.defaultAction)
			}
			.controlSize(.large)
		}
	}

	private func preview(_ result: PasswordImport.Result) -> some View {
		let codes = result.logins.filter { $0.code != nil }.count
		return VStack(alignment: .leading, spacing: 14) {
			Text(result.logins.count == 1
				? tr("1 password from \(result.source.name)", "来自 \(result.source.name) 的 1 个密码")
				: tr("\(result.logins.count) passwords from \(result.source.name)", "来自 \(result.source.name) 的 \(result.logins.count) 个密码"))
				.font(.title3.weight(.semibold))
			if codes > 0 || result.skipped > 0 {
				Text([codes > 0 ? tr("\(codes) with verification codes", "\(codes) 个带验证码") : nil,
					result.skipped > 0 ? tr("\(result.skipped) without a password are left out", "\(result.skipped) 个没有密码的条目被跳过") : nil]
					.compactMap { $0 }.joined(separator: " · "))
					.font(Typography.detail).foregroundStyle(.secondary)
			}
			VStack(spacing: 0) {
				ForEach(Array(result.logins.prefix(6).enumerated()), id: \.offset) { index, item in
					if index > 0 { Divider().padding(.leading, 48) }
					let login = AutofillLogin(title: item.title, sites: item.site.map { [$0] } ?? [], username: item.username, secret: item.secret)
					HStack(spacing: 10) {
						Image(nsImage: AutofillIcons.shared.tile(for: login)).resizable().frame(width: 26, height: 26)
						VStack(alignment: .leading, spacing: 0) {
							Text(login.displayTitle).font(.callout).lineLimit(1)
							Text(item.username).font(.caption).foregroundStyle(.secondary).lineLimit(1)
						}
						Spacer()
					}
					.padding(.horizontal, 12)
					.padding(.vertical, 7)
				}
				if result.logins.count > 6 {
					Divider()
					Text(tr("and \(result.logins.count - 6) more", "以及另外 \(result.logins.count - 6) 个"))
						.font(.caption).foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal, 12).padding(.vertical, 8)
				}
			}
			.background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			Toggle(isOn: $trashFile) {
				VStack(alignment: .leading, spacing: 1) {
					Text(tr("Move the exported file to the Trash", "将导出的文件移到废纸篓"))
					Text(tr("It holds your passwords in plain text.", "它以明文形式保存你的密码。"))
						.font(.caption).foregroundStyle(.secondary)
				}
			}
			.toggleStyle(.checkbox)
			if let failure {
				Text(failure).font(.caption).foregroundStyle(Theme.danger)
			}
			HStack {
				Spacer()
				Button(tr("Cancel", "取消"), action: done).keyboardShortcut(.cancelAction)
				Button(working ? tr("Importing…", "正在导入…") : tr("Import", "导入")) { commit(result) }
					.keyboardShortcut(.defaultAction)
					.disabled(working)
			}
			.controlSize(.large)
		}
	}

	private func finished(_ summary: AutofillVault.ImportSummary) -> some View {
		VStack(alignment: .leading, spacing: 14) {
			Label(summary.added == 1 ? tr("1 password added", "已添加 1 个密码") : tr("\(summary.added) passwords added", "已添加 \(summary.added) 个密码"),
				systemImage: "checkmark.circle.fill")
				.font(.title3.weight(.semibold))
				.foregroundStyle(.primary, .green)
			if summary.alreadySaved > 0 {
				Text(tr("\(summary.alreadySaved) were already in Gaze and were left as they are.", "\(summary.alreadySaved) 个已在 Gaze 中，保持不变。"))
					.font(Typography.detail).foregroundStyle(.secondary)
			}
			HStack {
				Spacer()
				Button(tr("Done", "完成"), action: done).keyboardShortcut(.defaultAction)
			}
			.controlSize(.large)
		}
	}

	private func choose() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.commaSeparatedText, .plainText]
		panel.allowsMultipleSelection = false
		panel.message = tr("Choose the passwords file you exported", "选择你导出的密码文件")
		panel.begin { response in
			guard response == .OK, let url = panel.url else { return }
			do {
				let data = try Data(contentsOf: url)
				result = try PasswordImport.parse(data)
				file = url
				failure = nil
			} catch {
				failure = (error as? LocalizedError)?.errorDescription ?? PasswordImport.Failure.unreadable.localizedDescription
			}
		}
	}

	private func commit(_ result: PasswordImport.Result) {
		working = true
		defer { working = false }
		do {
			summary = try vault.add(result.logins, from: result.source.name)
			if trashFile, let file { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
		} catch {
			failure = error.localizedDescription
		}
	}

	private static func icon(for bundleID: String) -> NSImage {
		if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
			return NSWorkspace.shared.icon(forFile: url.path)
		}
		return NSWorkspace.shared.icon(for: .commaSeparatedText)
	}
}
