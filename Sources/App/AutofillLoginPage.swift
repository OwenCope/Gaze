import AppKit
import SwiftUI

/// Whether the passwords are open on this visit to Autofill.
///
/// Shared by the Autofill page and the login pages inside it, so going into a login and back
/// doesn't ask again. Settings locks it on leaving Autofill, closing the window or switching to
/// another app, and a login page that is showing then closes.
@MainActor @Observable
final class AutofillSession {
	static let shared = AutofillSession()
	var unlocked = false

	func lock() { unlocked = false }
}

/// One login as a page inside Autofill, the way Passwords opens one: its tile and name, then
/// the account, the password and the code, where it's used and its notes, and deleting it.
struct AutofillLoginPage: View {
	@ObservedObject var vault: AutofillVault
	let loginID: UUID
	var sidebarShown: Bool
	/// Back to the list, after the login is deleted.
	let close: () -> Void

	@ObservedObject private var icons = AutofillIcons.shared
	@State private var secret: AutofillSecret?
	@State private var showsPassword = false
	@State private var copied: String?
	@State private var draft: AutofillDraft?
	@State private var confirmsDelete = false
	@State private var failure: String?
	@State private var notesHeight: CGFloat = 0

	private var login: AutofillLogin? { vault.logins.first { $0.id == loginID } }
	private var panelShape: RoundedRectangle {
		RoundedRectangle(cornerRadius: SettingsView.concentricRadius, style: .continuous)
	}

	var body: some View {
		ZStack {
			AboutDesk(blur: SettingsView.stageBlur, dim: 0.04)
			LinearGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .clear, location: 0.35),
				.init(color: .clear, location: 0.6), .init(color: .black.opacity(0.3), location: 1)],
				startPoint: .top, endPoint: .bottom)
				.allowsHitTesting(false)
			if let login {
				ScrollView {
					VStack(alignment: .leading, spacing: 14) {
						header(login)
							.padding(.top, 62)
							.padding(.horizontal, 16)
							.padding(.bottom, 6)
						account(login)
						if !login.sites.isEmpty || !(secret?.notes ?? "").isEmpty { whereAndNotes(login) }
						VStack(spacing: 0) {
							SettingRow(title: tr("Delete Password", "删除密码"),
								detail: tr("Removed from Gaze for good. Your account on the website stays as it is.",
									"从 Gaze 中永久移除。你在网站上的账户保持不变。")) {
								Button(tr("Delete…", "删除…"), role: .destructive) { confirmsDelete = true }
									.gazeButton()
									.fixedSize()
							}
						}
						.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
					}
					.padding(.horizontal, SettingsView.edgeGap)
					.padding(.bottom, SettingsView.edgeGap + 12)
					.frame(maxWidth: 640)
					.frame(maxWidth: .infinity)
				}
				.scrollIndicators(.never)
				.mask { ScrollEdgeFade(underTitle: true) }
			}
		}
		.environment(\.colorScheme, .dark)
		.onAppear { secret = try? vault.secret(for: loginID) }
		.sheet(item: $draft) { item in
			AutofillEditor(draft: item) { saved, newSecret in
				do {
					try vault.save(saved, secret: newSecret)
					secret = newSecret
					draft = nil
					icons.fetchMissing(for: vault.logins)
				} catch { failure = error.localizedDescription }
			} cancel: { draft = nil }
		}
		.confirmationDialog(tr("Delete this password?", "删除这个密码？"), isPresented: $confirmsDelete) {
			Button(tr("Delete \(login?.displayTitle ?? "")", "删除 \(login?.displayTitle ?? "")"), role: .destructive) {
				try? vault.delete(loginID)
				icons.prune(keeping: vault.logins)
				close()
			}
		} message: {
			Text(tr("It’s removed from Gaze for good. Your account on the website stays as it is.", "它会从 Gaze 中永久移除。你在网站上的账户保持不变。"))
		}
		.alert(tr("Something went wrong", "出现问题"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
			Button(tr("OK", "好")) { failure = nil }
		} message: { Text(failure ?? "") }
	}

	// MARK: - Parts

	private func header(_ login: AutofillLogin) -> some View {
		HStack(alignment: .center, spacing: 16) {
			Image(nsImage: icons.tile(for: login))
				.resizable()
				.interpolation(.high)
				.frame(width: 64, height: 64)
				.clipShape(.rect(cornerRadius: 15, style: .continuous))
				.shadow(color: .black.opacity(0.25), radius: 8, y: 3)
			VStack(alignment: .leading, spacing: 3) {
				Text(login.displayTitle)
					.font(.title2.weight(.bold))
					.lineLimit(1)
					.accessibilityAddTraits(.isHeader)
				if let site = login.sites.first {
					Text(site).font(Typography.detail).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
				}
			}
			.foregroundStyle(.white)
			.shadow(color: .black.opacity(0.25), radius: 6, y: 1)
			Spacer(minLength: 8)
			Button(tr("Edit", "编辑")) { if let secret { draft = AutofillDraft(login: login, secret: secret) } }
				.gazeButton()
				.fixedSize()
				.disabled(secret == nil)
		}
	}

	private func account(_ login: AutofillLogin) -> some View {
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
		.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
	}

	private func whereAndNotes(_ login: AutofillLogin) -> some View {
		VStack(spacing: 0) {
			ForEach(Array(login.sites.enumerated()), id: \.offset) { index, site in
				if index > 0 { RowDivider() }
				SettingRow(title: index == 0 ? tr("Website", "网站") : tr("Also on", "也用于"), detail: site) {
					if let url = URL(string: "https://" + site) {
						Link(destination: url) { Image(systemName: "arrow.up.forward.app") }
							.foregroundStyle(.white.opacity(0.7))
							.accessibilityLabel(tr("Open \(site)", "打开 \(site)"))
					}
				}
			}
			if let notes = secret?.notes, !notes.isEmpty {
				if !login.sites.isEmpty { RowDivider() }
				VStack(alignment: .leading, spacing: 4) {
					Text(tr("Notes", "备注")).font(Typography.row)
					ScrollView {
						Text(notes)
							.font(Typography.detail)
							.foregroundStyle(.white.opacity(0.75))
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
							.fixedSize(horizontal: false, vertical: true)
							.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notesHeight = $0 }
					}
					.scrollBounceBehavior(.basedOnSize)
					.frame(height: min(max(notesHeight, 16), 220))
					// More below: the last line fades out rather than being cut through.
					.mask {
						LinearGradient(stops: [.init(color: .black, location: 0),
							.init(color: .black, location: notesHeight > 220 ? 0.86 : 1),
							.init(color: .black.opacity(notesHeight > 220 ? 0 : 1), location: 1)],
							startPoint: .top, endPoint: .bottom)
					}
				}
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 10)
			}
		}
		.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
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
