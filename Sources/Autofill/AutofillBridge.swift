import AppKit
import SwiftUI
import os

/// Answers Gaze's browser extension.
///
/// One private socket, open to one signed program of Gaze's own: the browser's messenger
/// (`GazeAutofillHost`, which the browser starts for Gaze's extension only). Nothing is
/// answered while Autofill is off. A count comes back freely; a password or a code only
/// after the full face check, for the one login the person picked, on the exact site.
@MainActor
final class AutofillBridge {
	static let hostIdentifier = "com.gazeunlock.Gaze.AutofillHost"

	private let vault: AutofillVault
	private let approvals: GazeBrowserApproval
	private var listeners: [AutofillSocketListener] = []
	private var asking = false
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Autofill")

	init(vault: AutofillVault, approvals: GazeBrowserApproval) {
		self.vault = vault
		self.approvals = approvals
	}

	func start() {
		guard listeners.isEmpty else { return }
		let handle: @Sendable (AutofillRequest) async -> AutofillResponse = { [weak self] request in
			guard let self else { return .failure(request.requestID, Self.unavailable) }
			return await self.handle(request)
		}
		do {
			listeners.append(try AutofillSocketListener(folder: AutofillSocketListener.browserFolder, name: "autofill.sock",
				peer: Self.hostIdentifier, handler: handle))
		} catch {
			Self.logger.error("The browser can't reach Gaze's Autofill; filling in the browser stays off.")
		}
	}

	func stop() {
		listeners.forEach { $0.stop() }
		listeners = []
	}

	nonisolated static var unavailable: String {
		tr("Gaze Autofill isn’t available. Open Gaze and turn on Autofill.", "Gaze 自动填充不可用。请打开 Gaze 并开启自动填充。")
	}

	func handle(_ request: AutofillRequest) async -> AutofillResponse {
		let id = request.requestID
		guard Preferences.shared.autofillEnabled, AppServices.executionPolicy == .normal, vault.loadFailure == nil else {
			return .failure(id, Self.unavailable)
		}
		guard let host = request.validatedHost(), let origin = try? BrowserOrigin(request.origin) else {
			return .failure(id, BrowserBridgeError.insecureOrigin.localizedDescription)
		}
		switch request.operation {
		case .status:
			let here = vault.logins(forHost: host)
			return AutofillResponse(requestID: id, ok: true, count: here.filter(\.hasPassword).count, hasCode: here.contains(where: \.hasCode))
		case .fill:
			return await fill(request, host: host, origin: origin)
		case .code:
			return await code(request, host: host, origin: origin)
		case .save:
			return await save(request, host: host, origin: origin)
		}
	}

	private func fill(_ request: AutofillRequest, host: String, origin: BrowserOrigin) async -> AutofillResponse {
		let exact = vault.logins(forHost: host).filter(\.hasPassword)
		let related = vault.logins(relatedTo: host).filter(\.hasPassword)
		var candidates = exact + related
		if let chosen = request.loginID { candidates = candidates.filter { $0.id == chosen } }
		guard !candidates.isEmpty else {
			return .failure(request.requestID, tr("No password is saved for \(host).", "没有为 \(host) 存储密码。"))
		}
		let exactIDs = Set(exact.map(\.id))
		// A login saved for a related address is named with its own address, and is never
		// filled without the person picking it.
		let names = candidates.map { login in
			let name = login.username.isEmpty ? login.displayTitle : login.username
			return exactIDs.contains(login.id) ? name : "\(name) · \(login.sites.first ?? "")"
		}
		let mustAsk = candidates.contains { !exactIDs.contains($0.id) }
		do {
			let picked = try await approvals.faceCheck(origin: origin, title: tr("Fill your password", "填充你的密码"),
				choices: names, alwaysAsk: mustAsk)
			let login = candidates[picked ?? 0]
			let secret = try vault.secret(for: login.id)
			guard !secret.password.isEmpty else { throw AutofillVault.VaultError.missing }
			vault.markFilled(login.id)
			return AutofillResponse(requestID: request.requestID, ok: true, username: login.username, password: secret.password)
		} catch {
			return .failure(request.requestID, tr("Nothing was filled.", "未填充任何内容。"))
		}
	}

	private func code(_ request: AutofillRequest, host: String, origin: BrowserOrigin) async -> AutofillResponse {
		let candidates = vault.logins(forHost: host).filter(\.hasCode)
		guard !candidates.isEmpty else {
			return .failure(request.requestID, tr("No verification code is saved for \(host).", "没有为 \(host) 存储验证码。"))
		}
		do {
			let picked = try await approvals.faceCheck(origin: origin, title: tr("Fill your code", "填充你的验证码"),
				choices: candidates.map { $0.username.isEmpty ? $0.displayTitle : $0.username })
			let login = candidates[picked ?? 0]
			guard let code = try vault.secret(for: login.id).code else { throw AutofillVault.VaultError.missing }
			return AutofillResponse(requestID: request.requestID, ok: true, code: code.code())
		} catch {
			return .failure(request.requestID, tr("Nothing was filled.", "未填充任何内容。"))
		}
	}

	/// Asks in Gaze's own panel. A page can send this as often as it likes; only a click in
	/// Gaze saves anything, and only one question is ever open.
	private func save(_ request: AutofillRequest, host: String, origin: BrowserOrigin) async -> AutofillResponse {
		guard !asking, let username = request.username, let password = request.password else {
			return .failure(request.requestID, Self.unavailable)
		}
		let existing = vault.logins(forHost: host).first { $0.username.caseInsensitiveCompare(username) == .orderedSame }
		if let existing, (try? vault.secret(for: existing.id))?.password == password {
			return AutofillResponse(requestID: request.requestID, ok: true)
		}
		asking = true
		defer { asking = false }
		let panel = AutofillSavePanel(site: host, username: username, updating: existing != nil)
		guard await panel.ask() else { return .failure(request.requestID, tr("Not saved.", "未存储。")) }
		do {
			if let existing {
				var secret = try vault.secret(for: existing.id)
				secret.password = password
				try vault.save(existing, secret: secret)
			} else {
				let secret = AutofillSecret(password: password)
				try vault.save(AutofillLogin(title: "", sites: [host], username: username, secret: secret), secret: secret)
			}
			return AutofillResponse(requestID: request.requestID, ok: true)
		} catch {
			return .failure(request.requestID, error.localizedDescription)
		}
	}
}

/// "Save this password?", asked in a small panel of Gaze's own near the top of the screen.
@MainActor
private final class AutofillSavePanel: ObservableObject {
	let site: String
	let username: String
	let updating: Bool
	private var window: NSPanel?
	private var answer: CheckedContinuation<Bool, Never>?

	init(site: String, username: String, updating: Bool) {
		self.site = site
		self.username = username
		self.updating = updating
	}

	func ask() async -> Bool {
		await withCheckedContinuation { continuation in
			answer = continuation
			let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 170),
				styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
			panel.isOpaque = false
			panel.backgroundColor = .clear
			panel.level = .floating
			panel.hidesOnDeactivate = false
			panel.hasShadow = true
			panel.contentView = NSHostingView(rootView: AutofillSaveView(model: self))
			if let screen = NSScreen.main {
				panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 165, y: screen.visibleFrame.maxY - 184))
			}
			window = panel
			panel.orderFrontRegardless()
			// Unanswered, it goes after a minute and saves nothing.
			DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.finish(false) }
		}
	}

	func finish(_ saved: Bool) {
		window?.orderOut(nil)
		window = nil
		answer?.resume(returning: saved)
		answer = nil
	}
}

private struct AutofillSaveView: View {
	@ObservedObject var model: AutofillSavePanel

	var body: some View {
		VStack(spacing: 10) {
			Text(model.updating ? tr("Update the saved password?", "更新已存储的密码？") : tr("Save this password in Gaze?", "将此密码存储在 Gaze 中？"))
				.font(.headline)
			Text(model.username.isEmpty ? model.site : "\(model.username) · \(model.site)")
				.font(.callout)
				.foregroundStyle(.secondary)
				.lineLimit(1)
			Spacer(minLength: 0)
			HStack(spacing: 8) {
				Button(tr("Not Now", "以后再说")) { model.finish(false) }
					.gazeButton()
					.keyboardShortcut(.cancelAction)
				Button(model.updating ? tr("Update", "更新") : tr("Save", "存储")) { model.finish(true) }
					.gazeButton(.primary)
			}
		}
		.padding(20)
		.frame(width: 330, height: 170)
		.gazeGlassPanel(cornerRadius: 28, castsShadow: false)
	}
}
