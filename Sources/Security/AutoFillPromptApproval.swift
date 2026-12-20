import AppKit
import ApplicationServices
import Security
import os

/// Fills Apple's own password prompts after a face check.
///
/// This covers Apple password UI outside SecurityAgent (which `AdminPromptApproval`
/// handles): Apple AutoFill, LocalAuthentication Touch ID/password prompts, Apple
/// Account and passkey sign-in, and permission or unlock sheets inside Apple apps
/// such as System Settings.
///
/// There are two layouts:
/// - LocalAuthentication agent (`coreautha`) prompts, used when an app asks
///   LocalAuthentication directly. Touch ID prompts have a "Use Password…" or
///   "Enter Password" button; with the lid closed they show the secure field and
///   an OK button straight away.
/// - Embedded password sheets inside an Apple-signed app. With the lid closed the
///   sheet shows the password field and a button such as "AutoFill" or "Unlock";
///   Touch ID layouts show a "Use Password…" / "Enter Password" button first.
///
/// Gaze presses the fallback button if there is one, waits for the secure field,
/// enters this Mac's account password, and lets macOS authenticate or fill the
/// actual saved password itself. Gaze never reads or stores anything from Apple
/// Passwords.
///
/// Only after the face check:
/// - acts on Apple's signed LocalAuthentication UI agent, Apple's
///   AuthenticationServices helper, or on a password sheet inside an Apple-signed
///   app from /System/ or /Applications/,
/// - requires prompt text that asks for a password, AutoFill, passkey, sign-in,
///   system-settings unlock or permission approval,
/// - refuses prompts that mention Gaze, have more than one password field, or
///   target another account,
/// - refuses sheets that also ask for a name (a website's login in Safari is one), and
///   outside System's own apps takes only AutoFill and passkey sheets, since other words
///   on a sheet can come from a website or the app,
/// - fills only through the password field's accessibility value, in the process that
///   passed the checks, and presses the prompt's own button: never typed keys, which
///   another app could catch or redirect,
/// - fills one prompt per face check, and tries each prompt once without retrying a
///   refused or cancelled one.
@MainActor
final class AutoFillPromptApproval {
	private let store: FaceEnrollmentStore
	private let lockout: LockoutManager
	private let check: FaceApprovalCheck
	private var timer: Timer?
	private var busy = false
	private var handled: [AXUIElement] = []
	private var activationObserver: NSObjectProtocol?
	/// Most recent active app that is not the Apple agent or Gaze, for system
	/// prompts whose title names an account instead of the requesting app.
	private static var lastActivePID: pid_t?
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "AutoFillPrompt")
	private static let agentIdentifier = "com.apple.LocalAuthentication.UIAgent"
	private static let agentRequirement = "anchor apple and identifier \"com.apple.LocalAuthentication.UIAgent\""
	private static let helperIdentifier = "com.apple.AuthenticationServices.Helper"
	private static let helperRequirement = "anchor apple and identifier \"com.apple.AuthenticationServices.Helper\""

	enum Outcome: Equatable {
		case filled
		case stopped
		case faceFailed
		case unavailable
		case noPassword
		case ignored

		var summary: String {
			switch self {
			case .filled: return "Filled your Mac password into an Apple password prompt"
			case .stopped: return "Stopped before filling the prompt"
			case .faceFailed: return "Face check failed"
			case .unavailable: return "Face check wasn't ready"
			case .noPassword: return "No stored Mac password"
			case .ignored: return "Ignored a prompt that didn't pass Gaze's checks"
			}
		}

		var isSuccess: Bool { self == .filled }
	}

	private(set) static var lastOutcome: (outcome: Outcome, at: Date)?

	private static func report(_ outcome: Outcome) {
		lastOutcome = (outcome: outcome, at: Date())
	}

	init(store: FaceEnrollmentStore, lockout: LockoutManager, check: FaceApprovalCheck) {
		self.store = store
		self.lockout = lockout
		self.check = check
	}

	func start() {
		if activationObserver == nil {
			activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
				forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
				guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
				let bundleID = app.bundleIdentifier, pid = app.processIdentifier
				// Delivered on the main queue.
				MainActor.assumeIsolated {
					guard bundleID != Self.agentIdentifier, bundleID != Self.helperIdentifier,
						pid != getpid() else { return }
					Self.lastActivePID = pid
				}
			}
		}
		guard timer == nil else { return }
		let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
			MainActor.assumeIsolated { self?.poll() }
		}
		RunLoop.main.add(timer, forMode: .common)
		self.timer = timer
	}

	func stop() {
		timer?.invalidate()
		timer = nil
	}

	private var enabled: Bool {
		Preferences.shared.approveAutoFillPrompts && !Preferences.shared.isPaused
			&& UnlockExecutionPolicy.current == .normal
	}

	/// Declined checks in a row; two of them pause handling so a flood of prompts
	/// cannot wear the user down into nodding.
	private var declines = 0
	private var pausedUntil: ContinuousClock.Instant?

	// MARK: - Finding a prompt

	private struct ParsedTitle {
		enum Kind: Equatable {
			case requester(name: String, reason: String)
			case autoFill(target: String)
			case signIn(target: String)
		}

		let kind: Kind

		var requesterName: String? {
			if case .requester(let name, _) = kind { return name }
			return nil
		}

		var actionText: String {
			switch kind {
			case .requester(_, let reason): return "is trying to \(reason)"
			case .autoFill(let target): return "wants to AutoFill “\(target)”"
			case .signIn(let target): return "wants to sign in with “\(target)”"
			}
		}
	}

	private enum PromptKind: Equatable {
		case localAuthenticationAgent
		case authenticationHelper
		case hostSheet(name: String, path: String)
	}

	private struct Prompt {
		let pid: pid_t
		let window: AXUIElement
		let field: AXUIElement?
		let usePasswordButton: AXUIElement?
		let buttons: [AXUIElement]
		let texts: [String]
		let otherStrings: [String]
		let title: ParsedTitle?
		let secureFieldCount: Int
		/// Boxes that take a name or other text. A sheet asking for a name and a password
		/// is a sign-in for something else, like a website's login in Safari.
		let plainFieldCount: Int
		let kind: PromptKind
	}

	private struct Requester: Equatable {
		let name: String
		let action: String
		let path: String
		let signer: String
		let kind: PromptKind
	}

	private enum Evaluation {
		case allowed(Requester)
		case refused(String)
	}

	private func poll() {
		if let pausedUntil {
			guard ContinuousClock.now >= pausedUntil else { return }
			self.pausedUntil = nil
		}
		guard enabled, !busy, AXIsProcessTrusted(), AutofillConsoleSession.current() != nil else {
			if !busy { handled.removeAll() }
			return
		}
		// Forgotten once off screen, not only once gone: Apple's agent hides a cancelled prompt
		// and shows the same window again for the next one, which stayed "handled" until Gaze
		// restarted. Shown again, it is a new request and gets a new face check.
		handled.removeAll { !Self.isOpen($0) || !Self.isOnScreen($0) }

		// 1. LocalAuthentication agent (coreautha) prompts.
		for agent in NSRunningApplication.runningApplications(withBundleIdentifier: Self.agentIdentifier) {
			guard let prompt = Self.agentPrompts(in: agent.processIdentifier).first(where: { candidate in
				!handled.contains(where: { CFEqual($0, candidate.window) })
			}) else { continue }
			handled.append(prompt.window)
			guard Self.isAppleAgent(pid: prompt.pid) else {
				Self.logger.error("An AutoFill prompt came from a process that isn't Apple's LocalAuthentication UI agent; ignoring it.")
				continue
			}
			// Re-read on every prompt rather than trusting the cached setting alone.
			guard Preferences.autoFillPromptApprovalIsStored() else {
				Self.logger.notice("Not handling the AutoFill prompt: the setting is not confirmed in the keychain.")
				continue
			}
			guard let requester = Self.beginHandling(prompt) else { continue }
			busy = true
			Task { [weak self] in
				await self?.approve(prompt, requester: requester)
				self?.busy = false
			}
			return
		}

		// 2. Apple's passkey/sign-in helper, used for some passkey prompts.
		for helper in NSWorkspace.shared.runningApplications where helper.bundleIdentifier == Self.helperIdentifier {
			guard let prompt = Self.helperPrompts(in: helper.processIdentifier).first(where: { candidate in
				!handled.contains(where: { CFEqual($0, candidate.window) })
			}) else { continue }
			handled.append(prompt.window)
			guard Self.isAppleHelper(pid: prompt.pid) else {
				Self.logger.error("A passkey prompt came from a process that isn't Apple's AuthenticationServices helper; ignoring it.")
				continue
			}
			guard Preferences.autoFillPromptApprovalIsStored() else {
				Self.logger.notice("Not handling the passkey prompt: the setting is not confirmed in the keychain.")
				continue
			}
			guard let requester = Self.beginHandling(prompt) else { continue }
			busy = true
			Task { [weak self] in
				await self?.approve(prompt, requester: requester)
				self?.busy = false
			}
			return
		}

		// 3. Embedded AutoFill sheets in the active Apple-signed host app (Safari).
		guard let host = NSWorkspace.shared.frontmostApplication,
			host.processIdentifier != getpid(),
			let hostName = host.localizedName,
			!hostName.localizedCaseInsensitiveContains("gaze"),
			let hostPath = Self.resolvedPath(of: host),
			hostPath.hasPrefix("/System/") || hostPath.hasPrefix("/Applications/") else { return }
		var prompts = Self.hostSheetPrompts(in: host.processIdentifier, hostName: hostName, hostPath: hostPath)
		let systemWide = AXUIElementCreateSystemWide()
		prompts.sort { first, second in
			let firstFocused = first.field.map { Self.isFocused($0, systemWide: systemWide) } ?? false
			let secondFocused = second.field.map { Self.isFocused($0, systemWide: systemWide) } ?? false
			return firstFocused && !secondFocused
		}
		for prompt in prompts {
			guard !handled.contains(where: { CFEqual($0, prompt.window) }) else { continue }
			handled.append(prompt.window)
			guard Self.isAppleSigned(pid: host.processIdentifier) else {
				Self.logger.notice("An AutoFill sheet came from a host app that isn't Apple-signed; ignoring it.")
				continue
			}
			guard Preferences.autoFillPromptApprovalIsStored() else {
				Self.logger.notice("Not handling the AutoFill sheet: the setting is not confirmed in the keychain.")
				continue
			}
			guard let requester = Self.beginHandling(prompt) else { continue }
			busy = true
			Task { [weak self] in
				await self?.approve(prompt, requester: requester)
				self?.busy = false
			}
			return
		}
	}

	/// Evaluates a prompt already marked handled and either returns the requester
	/// or logs why it was ignored.
	private static func beginHandling(_ prompt: Prompt) -> Requester? {
		switch evaluate(prompt) {
		case .refused(let reason):
			if reason == "not an Apple password prompt" || reason == "not a password prompt" {
				logger.notice("Skipping a sheet that isn't an Apple password prompt (\(sheetSignature(prompt), privacy: .public)).")
			} else {
				logger.notice("Not handling the Apple password prompt: \(reason, privacy: .public) (\(sheetSignature(prompt), privacy: .public)).")
				report(.ignored)
			}
			return nil
		case .allowed(let requester):
			logger.notice("Found Apple password prompt for \(requester.name, privacy: .public) (\(sheetSignature(prompt), privacy: .public)).")
			return requester
		}
	}

	private static func sheetSignature(_ prompt: Prompt) -> String {
		let all = (prompt.texts + prompt.otherStrings).joined(separator: "\n").lowercased()
		var flags: [String] = []
		for key in ["autofill", "auto fill", "touch id", "password", "use password", "enter password", "unlock", "modify settings", "apple account", "sign in", "cancel", "fill"] where all.contains(key) {
			flags.append(key)
		}
		return "texts=\(prompt.texts.count) flags=[\(flags.joined(separator: ","))] fields=\(prompt.secureFieldCount) field=\(prompt.field != nil) fallback=\(prompt.usePasswordButton != nil)"
	}

	private static func agentPrompts(in pid: pid_t) -> [Prompt] {
		let app = AXUIElementCreateApplication(pid)
		var found: [Prompt] = []
		for window in elements(app, kAXWindowsAttribute) {
			var secure: AXUIElement?
			var secureCount = 0
			var plainCount = 0
			var fallbackButton: AXUIElement?
			var buttons: [AXUIElement] = []
			var texts: [String] = []
			var others: [String] = []
			walk(window, depth: 0) { element in
				let role = string(element, kAXRoleAttribute)
				for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
					if let text = string(element, attribute), !text.isEmpty { others.append(text) }
				}
				switch role {
				case kAXTextFieldRole:
					if string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole {
						secure = element
						secureCount += 1
					} else {
						plainCount += 1
					}
				case kAXTextAreaRole, kAXComboBoxRole:
					plainCount += 1
				case kAXStaticTextRole:
					if let text = string(element, kAXValueAttribute) { texts.append(text) }
				case kAXButtonRole:
					buttons.append(element)
					if fallbackButton == nil, let label = buttonLabel(element), isPasswordButtonLabel(label) {
						fallbackButton = element
					}
				default: break
				}
			}
			// Gaze's own prompts must never approve themselves.
			guard !(texts + others).contains(where: { $0.localizedCaseInsensitiveContains("gaze") }) else { continue }
			guard let title = parseTitle(texts) else { continue }
			// The Touch ID layout has no secure field until the fallback button is pressed.
			guard secure != nil || fallbackButton != nil else { continue }
			found.append(Prompt(pid: pid, window: window, field: secure, usePasswordButton: fallbackButton,
				buttons: buttons, texts: texts, otherStrings: others, title: title,
				secureFieldCount: secureCount, plainFieldCount: plainCount, kind: .localAuthenticationAgent))
		}
		return found
	}

	/// Finds Apple's passkey/sign-in prompt windows without walking into web content.
	private static func helperPrompts(in pid: pid_t) -> [Prompt] {
		let app = AXUIElementCreateApplication(pid)
		var found: [Prompt] = []
		for window in elements(app, kAXWindowsAttribute) {
			var secure: AXUIElement?
			var secureCount = 0
			var plainCount = 0
			var fallbackButton: AXUIElement?
			var buttons: [AXUIElement] = []
			var texts: [String] = []
			var others: [String] = []
			walkPrompt(window, depth: 0) { element in
				let role = string(element, kAXRoleAttribute)
				for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
					if let text = string(element, attribute), !text.isEmpty { others.append(text) }
				}
				switch role {
				case kAXStaticTextRole:
					if let text = string(element, kAXValueAttribute), !text.isEmpty { texts.append(text) }
				case kAXTextFieldRole:
					if string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole {
						secure = element
						secureCount += 1
					} else {
						plainCount += 1
					}
				case kAXTextAreaRole, kAXComboBoxRole:
					plainCount += 1
				case kAXButtonRole:
					buttons.append(element)
					if fallbackButton == nil, let label = buttonLabel(element), isPasswordButtonLabel(label) {
						fallbackButton = element
					}
				default: break
				}
			}
			guard secure != nil || fallbackButton != nil else { continue }
			guard !(texts + others).contains(where: { $0.localizedCaseInsensitiveContains("gaze") }) else { continue }
			found.append(Prompt(pid: pid, window: window, field: secure, usePasswordButton: fallbackButton,
				buttons: buttons, texts: texts, otherStrings: others, title: nil,
				secureFieldCount: secureCount, plainFieldCount: plainCount, kind: .authenticationHelper))
		}
		return found
	}

	private static func hostSheetPrompts(in pid: pid_t, hostName: String, hostPath: String) -> [Prompt] {
		let app = AXUIElementCreateApplication(pid)
		var found: [Prompt] = []
		for sheet in sheets(in: app) {
			var secure: AXUIElement?
			var secureCount = 0
			var plainCount = 0
			var fallbackButton: AXUIElement?
			var buttons: [AXUIElement] = []
			var texts: [String] = []
			var others: [String] = []
			walkPrompt(sheet, depth: 0) { element in
				let role = string(element, kAXRoleAttribute)
				for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
					if let text = string(element, attribute), !text.isEmpty { others.append(text) }
				}
				switch role {
				case kAXStaticTextRole:
					if let text = string(element, kAXValueAttribute), !text.isEmpty { texts.append(text) }
				case kAXTextFieldRole:
					if string(element, kAXSubroleAttribute) == kAXSecureTextFieldSubrole {
						secure = element
						secureCount += 1
					} else {
						plainCount += 1
					}
				case kAXTextAreaRole, kAXComboBoxRole:
					plainCount += 1
				case kAXButtonRole:
					buttons.append(element)
					if fallbackButton == nil, let label = buttonLabel(element), isPasswordButtonLabel(label) {
						fallbackButton = element
					}
				default: break
				}
			}
			guard secure != nil || fallbackButton != nil else { continue }
			guard !(texts + others).contains(where: { $0.localizedCaseInsensitiveContains("gaze") }) else { continue }
			found.append(Prompt(pid: pid, window: sheet, field: secure, usePasswordButton: fallbackButton,
				buttons: buttons, texts: texts, otherStrings: others, title: parseTitle(texts),
				secureFieldCount: secureCount, plainFieldCount: plainCount, kind: .hostSheet(name: hostName, path: hostPath)))
		}
		return found
	}

	/// Finds `AXSheet` elements in the app's focused (or main) window without
	/// walking into web content. Background windows can hold their own sheets;
	/// acting on those would waste an approval on the wrong prompt.
	private static func sheets(in app: AXUIElement) -> [AXUIElement] {
		var roots: [AXUIElement] = []
		var focusedValue: CFTypeRef?
		if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focusedValue) == .success,
			let focusedValue, CFGetTypeID(focusedValue) == AXUIElementGetTypeID() {
			roots.append(focusedValue as! AXUIElement)
		}
		if roots.isEmpty {
			var mainValue: CFTypeRef?
			if AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &mainValue) == .success,
				let mainValue, CFGetTypeID(mainValue) == AXUIElementGetTypeID() {
				roots.append(mainValue as! AXUIElement)
			}
		}
		if roots.isEmpty { roots = elements(app, kAXWindowsAttribute) }
		var found: [AXUIElement] = []
		func scan(_ element: AXUIElement, depth: Int) {
			guard depth < 8 else { return }
			let role = string(element, kAXRoleAttribute)
			let subrole = string(element, kAXSubroleAttribute)
			if role == kAXSheetRole || subrole == kAXSheetRole {
				if !found.contains(where: { CFEqual($0, element) }) { found.append(element) }
				return
			}
			if role == "AXWebArea" { return }
			for child in elements(element, kAXChildrenAttribute) { scan(child, depth: depth + 1) }
		}
		for root in roots { scan(root, depth: 0) }
		return found
	}

	/// Apple-signed and identified as the LocalAuthentication UI agent.
	private static func isAppleAgent(pid: pid_t) -> Bool {
		var code: SecCode?
		let attributes = [kSecGuestAttributePid: pid] as CFDictionary
		guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
		var requirement: SecRequirement?
		guard SecRequirementCreateWithString(agentRequirement as CFString, [], &requirement) == errSecSuccess,
			let requirement else { return false }
		return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
	}

	/// Apple-signed and identified as the AuthenticationServices helper.
	private static func isAppleHelper(pid: pid_t) -> Bool {
		var code: SecCode?
		let attributes = [kSecGuestAttributePid: pid] as CFDictionary
		guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
		var requirement: SecRequirement?
		guard SecRequirementCreateWithString(helperRequirement as CFString, [], &requirement) == errSecSuccess,
			let requirement else { return false }
		return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
	}

	/// The identifier a process is signed with: part of its signature, so it can't be faked
	/// without breaking it.
	private static func signingIdentifier(pid: pid_t) -> String? {
		var code: SecCode?
		var staticCode: SecStaticCode?
		var information: CFDictionary?
		let attributes = [kSecGuestAttributePid: pid] as CFDictionary
		guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
			SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
			SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
			let info = information as? [String: Any] else { return nil }
		return info[kSecCodeInfoIdentifier as String] as? String
	}

	/// Apple's own sign-in UI: signed by Apple ("anchor apple", so no notarized third party
	/// passes) and identified as part of LocalAuthentication or AuthenticationServices.
	private static func isAppleAuthenticationUI(pid: pid_t) -> Bool {
		guard isAppleSigned(pid: pid), let identifier = signingIdentifier(pid: pid) else { return false }
		return identifier.hasPrefix("com.apple.LocalAuthentication") || identifier.hasPrefix("com.apple.AuthenticationServices")
	}

	/// Apple-signed only: no notarized third-party passes.
	private static func isAppleSigned(pid: pid_t) -> Bool {
		var code: SecCode?
		let attributes = [kSecGuestAttributePid: pid] as CFDictionary
		guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
		var requirement: SecRequirement?
		guard SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
			let requirement else { return false }
		return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
	}

	private static func resolvedPath(of app: NSRunningApplication) -> String? {
		(app.executableURL ?? app.bundleURL)?.resolvingSymlinksInPath().standardizedFileURL.path
	}

	private static func isPasswordButtonLabel(_ raw: String) -> Bool {
		var label = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		while let last = label.last, ".…".contains(last) { label.removeLast() }
		label = label.trimmingCharacters(in: .whitespaces)
		return label == "use password" || label == "enter password" || label == "use password once"
	}

	private static func parseTitle(_ texts: [String]) -> ParsedTitle? {
		for raw in texts {
			let whole = raw.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !whole.isEmpty else { continue }
			let lines = whole.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
			var candidates = lines.filter { !$0.isEmpty }
			if !candidates.contains(whole) { candidates.append(whole) }
			for line in candidates {
				if let range = line.range(of: " is trying to ", options: [.caseInsensitive]) {
					let rawName = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
					let name = unquoted(rawName) ?? rawName
					var reason = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
					while let last = reason.last, ".。!！".contains(last) { reason.removeLast() }
					if !name.isEmpty, !reason.isEmpty, !name.contains(where: { quoteCharacters.contains($0) }) {
						return ParsedTitle(kind: .requester(name: name, reason: reason))
					}
					continue
				}
				if let target = quotedTarget(after: "AutoFill for ", in: line) {
					return ParsedTitle(kind: .autoFill(target: target))
				}
				if let target = quotedTarget(after: "Sign in with ", in: line) {
					return ParsedTitle(kind: .signIn(target: target))
				}
			}
		}
		return nil
	}

	private static let quotePairs: [(Character, Character)] = [("“", "”"), ("\"", "\""), ("‘", "’"), ("'", "'")]
	private static let quoteCharacters: Set<Character> = ["“", "”", "\"", "‘", "’", "'", "«", "»", "„", "‟"]

	private static func unquoted(_ raw: String) -> String? {
		var value = raw
		for (open, close) in quotePairs where value.count >= 2 && value.first == open && value.last == close {
			value = String(value.dropFirst().dropLast())
			break
		}
		guard !value.isEmpty else { return nil }
		return value
	}

	/// Reads the quoted account or site after a system AutoFill/sign-in title
	/// prefix, e.g. `AutoFill for “name@example.com”.` or `Sign in with “Name”.`
	private static func quotedTarget(after prefix: String, in line: String) -> String? {
		guard line.count >= prefix.count, line.prefix(prefix.count).caseInsensitiveCompare(prefix) == .orderedSame else { return nil }
		var rest = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
		while let last = rest.last, ".。!！".contains(last) { rest.removeLast() }
		rest = rest.trimmingCharacters(in: .whitespaces)
		guard let target = unquoted(rest), target.count <= 160,
			!target.contains(where: { quoteCharacters.contains($0) || $0.isNewline }) else { return nil }
		return target
	}

	/// The last active non-agent app, used for system prompts whose title
	/// contains an account or site instead of naming the app.
	private static func activeAppleApp() -> NSRunningApplication? {
		func eligible(_ app: NSRunningApplication) -> Bool {
			guard app.processIdentifier != getpid(), app.bundleIdentifier != agentIdentifier,
				app.bundleIdentifier != helperIdentifier else { return false }
			return !(app.localizedName ?? "").localizedCaseInsensitiveContains("gaze")
		}
		if let front = NSWorkspace.shared.frontmostApplication, eligible(front) { return front }
		if let pid = lastActivePID, let app = NSRunningApplication(processIdentifier: pid), eligible(app) { return app }
		return nil
	}

	private static func displayName(of app: NSRunningApplication) -> String {
		var name = app.localizedName ?? ""
		if let bundleURL = app.bundleURL, let bundle = Bundle(url: bundleURL),
			let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
			name = display
		}
		if name.hasSuffix(" (System Settings)") { name.removeLast(" (System Settings)".count) }
		if name.isEmpty { name = app.executableURL?.lastPathComponent ?? "Apple" }
		return name
	}

	private static func normalizedName(_ raw: String) -> String {
		var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		if name.hasPrefix("com.apple.") { name.removeFirst("com.apple.".count) }
		return name
	}

	private static func appNames(_ app: NSRunningApplication) -> [String] {
		var names: [String] = []
		if let name = app.localizedName { names.append(name) }
		if let name = app.executableURL?.lastPathComponent { names.append(name) }
		if let url = app.bundleURL {
			if let bundle = Bundle(url: url) {
				for key in ["CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"] {
					if let name = bundle.object(forInfoDictionaryKey: key) as? String { names.append(name) }
				}
			}
			names.append(url.deletingPathExtension().lastPathComponent)
		}
		return names
	}

	/// Whether Gaze may handle this prompt. Never filled: prompts that mention
	/// Gaze, prompts for other accounts, requesters with no matching running process,
	/// sheets outside Apple-signed apps, prompts with more than one password field,
	/// and anything not Apple-signed from /System or /Applications. Multiple
	/// processes with the same name are accepted only when they are the same
	/// Apple-signed helper bundle.
	private static func evaluate(_ prompt: Prompt) -> Evaluation {
		guard prompt.secureFieldCount <= 1 else {
			return .refused("the prompt has more than one password field")
		}
		switch prompt.kind {
		case .localAuthenticationAgent:
			return evaluateAgentPrompt(prompt)
		case .authenticationHelper:
			let all = (prompt.texts + prompt.otherStrings).joined(separator: "\n")
			let lower = all.lowercased()
			guard prompt.field != nil || prompt.usePasswordButton != nil else {
				return .refused("the prompt has no password field or password button")
			}
			guard !lower.contains("gaze") else { return .refused("the prompt mentions Gaze") }
			guard lower.contains("password") || lower.contains("passkey") || lower.contains("sign in")
				|| lower.contains("touch id") || lower.contains("authentication") else {
				return .refused("not a password prompt")
			}
			guard isAppleHelper(pid: prompt.pid) else {
				return .refused("the helper is not Apple-signed")
			}
			return .allowed(Requester(name: "Apple AuthenticationServices",
				action: "wants to sign in with a passkey",
				path: "/System/Library/Frameworks/AuthenticationServices.framework", signer: "Apple", kind: prompt.kind))
		case .hostSheet(let hostName, let hostPath):
			let all = (prompt.texts + prompt.otherStrings).joined(separator: "\n")
			let lower = all.lowercased()
			guard !hostName.isEmpty, !hostName.localizedCaseInsensitiveContains("gaze") else {
				return .refused("requester is Gaze or unnamed")
			}
			let mentionsAutoFill = lower.contains("autofill") || lower.contains("auto fill")
				|| lower.contains("touch id to fill passwords")
				|| lower.contains("touch id to fill credit card")
				|| lower.contains("automatically fill in")
			let mentionsPasskey = lower.contains("passkey")
				|| lower.contains("security key")
				|| lower.contains("computer account password")
			let accountNames = [NSFullUserName(), NSUserName()].filter { !$0.isEmpty }
			let mentionsCurrentAccount = accountNames.contains(where: { prompt.texts.joined(separator: "\n").contains($0) })
			let hasRequesterTitle: Bool = {
				if case .requester? = prompt.title?.kind { return true }
				return false
			}()
			let mentionsSystemAuth = lower.contains("unlock system settings")
				|| (lower.contains("system settings") && lower.contains("unlock"))
				|| (hasRequesterTitle && mentionsCurrentAccount
					&& (lower.contains("password") || lower.contains("passkey") || lower.contains("touch id")))
				|| lower.contains("wants to make changes")
				|| lower.contains("is trying to make changes")
				|| lower.contains("modify system settings")
				|| lower.contains("modify settings")
				|| lower.contains("trying to unlock")
				|| lower.contains("wants to unlock")
				|| lower.contains("enter your password to allow")
				|| lower.contains("touch id or enter your password")
				|| lower.contains("authentication required")
				|| (lower.contains("password") && (lower.contains("system settings")
					|| lower.contains("unlock") || lower.contains("modify settings")))
			guard prompt.plainFieldCount == 0 else {
				// A website's own login sheet in Safari asks for a name too, and shows words the
				// site chose: filling it would send this Mac's password to the site.
				return .refused("the sheet asks for a name as well as a password")
			}
			// Words like "unlock" or "system settings" can come from a website or an app's own
			// text, so only System's own apps are taken on them. Elsewhere only AutoFill and
			// passkey sheets.
			let isSystemHost = hostPath.hasPrefix("/System/")
			guard mentionsAutoFill || mentionsPasskey || (isSystemHost && mentionsSystemAuth) else {
				return .refused("not a password prompt")
			}
			guard prompt.field != nil || prompt.usePasswordButton != nil else {
				return .refused("the sheet has no password field or password button")
			}
			guard isAppleSigned(pid: prompt.pid) else {
				return .refused("the host app is not Apple-signed")
			}
			guard hostPath.hasPrefix("/System/") || hostPath.hasPrefix("/Applications/") else {
				return .refused("the host app is outside the system and applications folders")
			}
			let name = prompt.title?.requesterName ?? hostName
			let action = prompt.title?.actionText ?? "wants your Mac password"
			return .allowed(Requester(name: name, action: action,
				path: hostPath, signer: "Apple", kind: prompt.kind))
		}
	}

	private static func evaluateAgentPrompt(_ prompt: Prompt) -> Evaluation {
		guard let title = prompt.title else { return .refused("not an Apple password prompt") }
		switch title.kind {
		case .requester(let name, _):
			guard !name.isEmpty, !name.localizedCaseInsensitiveContains("gaze") else {
				return .refused("requester is Gaze or unnamed")
			}
			if prompt.field != nil {
				let joined = prompt.texts.joined(separator: "\n")
				let accountNames = [NSFullUserName(), NSUserName()].filter { !$0.isEmpty }
				guard accountNames.contains(where: { joined.contains($0) }) else {
					return .refused("the prompt is not for this account")
				}
			}
			let target = normalizedName(name)
			let matches = NSWorkspace.shared.runningApplications.filter { app in
				guard app.bundleIdentifier != agentIdentifier, app.processIdentifier != getpid() else { return false }
				return appNames(app).contains { normalizedName($0) == target }
			}
			guard !matches.isEmpty else { return .refused("no running app matches the requester") }
			var identities: [(bundleID: String, path: String)] = []
			for app in matches {
				guard isAppleSigned(pid: app.processIdentifier) else {
					return .refused("the requesting app is not Apple-signed")
				}
				let path = resolvedPath(of: app) ?? ""
				guard !path.isEmpty, path.hasPrefix("/System/") || path.hasPrefix("/Applications/") else {
					return .refused("the requesting app is outside the system and applications folders")
				}
				identities.append((app.bundleIdentifier ?? path, path))
			}
			let first = identities[0]
			guard identities.allSatisfy({ $0.bundleID == first.bundleID && $0.path == first.path }) else {
				return .refused("more than one unrelated app matches the requester")
			}
			return .allowed(Requester(name: name, action: title.actionText, path: first.path,
				signer: "Apple", kind: prompt.kind))
		case .autoFill, .signIn:
			let joined = prompt.texts.joined(separator: "\n")
			let lower = joined.lowercased()
			let accountNames = [NSFullUserName(), NSUserName()].filter { !$0.isEmpty }
			guard accountNames.contains(where: { joined.contains($0) }) else {
				return .refused("the prompt is not for this account")
			}
			guard lower.contains("password") || lower.contains("passkey") || lower.contains("touch id") else {
				return .refused("not a password prompt")
			}
			guard prompt.field != nil || prompt.usePasswordButton != nil else {
				return .refused("the prompt has no password field or password button")
			}
			guard let app = activeAppleApp() else { return .refused("no active Apple app for the prompt") }
			guard isAppleSigned(pid: app.processIdentifier) else {
				return .refused("the active app is not Apple-signed")
			}
			let path = resolvedPath(of: app) ?? ""
			guard !path.isEmpty, path.hasPrefix("/System/") || path.hasPrefix("/Applications/") else {
				return .refused("the active app is outside the system and applications folders")
			}
			return .allowed(Requester(name: displayName(of: app), action: title.actionText, path: path,
				signer: "Apple", kind: prompt.kind))
		}
	}

	// MARK: - Approving

	private func approve(_ prompt: Prompt, requester: Requester) async {
		guard (try? PasswordVault.containsPassword()) == true, !PasswordVault.isStale else {
			Self.report(.noPassword)
			Self.logger.notice("Not handling the Apple password prompt: no usable stored account password.")
			return
		}
		let subject = "\(requester.name) \(requester.action)"
		// Apple's own prompt already shows the request in full. A second box behind
		// it just covers the system box and repeats the same text.
		let outcome = await check.run(subject: subject,
			isStillWanted: { [weak self] in self?.enabled == true && Self.isOpen(prompt.window) },
			onApproved: { [weak self] in
				guard let self else { return false }
				return await self.confirmAndFill(prompt, requester: requester)
			})
		Self.logger.notice("Apple password prompt check ended: \(String(describing: outcome), privacy: .public)")
		switch outcome {
		case .approved:
			declines = 0
			Self.report(.filled)
		case .cancelled:
			// A check that stopped (the prompt closed, the camera paused, nobody in view) is not a
			// face that failed: it doesn't count toward the pause. Counting it silenced every
			// prompt for five minutes after one stop and one cancel, until Gaze was restarted.
			Self.report(.stopped)
		case .failed:
			Self.report(.faceFailed)
			declines += 1
			if declines >= 2 {
				declines = 0
				pausedUntil = ContinuousClock.now.advanced(by: .seconds(300))
				Self.logger.notice("Two Apple password prompts in a row failed; not handling them for 5 minutes.")
			}
		case .unavailable:
			Self.report(.unavailable)
		}
	}

	private static func prompts(matching prompt: Prompt) -> [Prompt] {
		switch prompt.kind {
		case .localAuthenticationAgent:
			return agentPrompts(in: prompt.pid)
		case .authenticationHelper:
			return helperPrompts(in: prompt.pid)
		case .hostSheet(let name, let path):
			return hostSheetPrompts(in: prompt.pid, hostName: name, hostPath: path)
		}
	}

	/// Runs only after the face and nod passed. Presses the password fallback
	/// button on the Touch ID layout if there is one, waits for the secure field,
	/// then fills only if the prompt still passes every check.
	private func confirmAndFill(_ prompt: Prompt, requester: Requester) async -> Bool {
		var current = Self.prompts(matching: prompt).first { CFEqual($0.window, prompt.window) }
		if current?.field == nil {
			guard let button = current?.usePasswordButton ?? prompt.usePasswordButton else { return false }
			AXUIElementPerformAction(button, kAXPressAction as CFString)
			current = nil
			for _ in 0..<25 {
				try? await Task.sleep(for: .milliseconds(100))
				let all = Self.prompts(matching: prompt)
				if let same = all.first(where: { CFEqual($0.window, prompt.window) }), same.field != nil {
					current = same
					break
				}
				let candidates = all.filter { candidate in
					guard candidate.field != nil, !handled.contains(where: { CFEqual($0, candidate.window) }) else { return false }
					if case .allowed(let again) = Self.evaluate(candidate), again == requester { return true }
					return false
				}
				if candidates.count == 1 {
					current = candidates[0]
					break
				}
			}
		}
		guard let current, current.field != nil else {
			Self.logger.notice("The checked Apple password prompt did not show its password field; not filling.")
			return false
		}
		if !handled.contains(where: { CFEqual($0, current.window) }) { handled.append(current.window) }
		// The keychain marker was read when this prompt was found; once per approval is enough.
		guard enabled, current.kind == prompt.kind else {
			return false
		}
		switch prompt.kind {
		case .localAuthenticationAgent:
			guard Self.isAppleAgent(pid: current.pid) else { return false }
		case .authenticationHelper:
			guard Self.isAppleHelper(pid: current.pid) else { return false }
		case .hostSheet:
			guard Self.isAppleSigned(pid: current.pid) else { return false }
		}
		switch Self.evaluate(current) {
		case .refused(let reason):
			Self.logger.notice("The Apple password prompt changed after the face check (\(reason, privacy: .public)); not filling.")
			return false
		case .allowed(let again):
			guard again == requester else {
				Self.logger.notice("The Apple password prompt's requester changed after the face check; not filling.")
				return false
			}
		}
		guard fill(current) else { return false }
		// The prompt can ignore the first press. Press the same sheet's own button once more if
		// it is still there, and fill nothing else: a second prompt needs a second face check.
		try? await Task.sleep(for: .milliseconds(400))
		if let same = Self.prompts(matching: prompt).first(where: { CFEqual($0.window, current.window) }),
			same.kind == prompt.kind, case .allowed(let again) = Self.evaluate(same), again == requester {
			Self.submit(same)
		}
		return true
	}

	/// Sets the password through the field's accessibility value and presses the prompt's own
	/// button. Never as typed keys: keystrokes go wherever the focus is when they land, and
	/// another app could take the focus, or read the keys, on the way. The value goes straight
	/// to the field, and only once the field is a password field in the very process that
	/// passed the checks.
	@discardableResult
	private func fill(_ prompt: Prompt) -> Bool {
		guard let field = prompt.field else { return false }
		var owner: pid_t = 0
		let subrole = Self.string(field, kAXSubroleAttribute)
		// A password field, in the process that passed the checks, or in Apple's own sign-in UI
		// drawn inside that prompt: newer macOS draws a passkey prompt's field in a separate
		// LocalAuthentication or AuthenticationServices process, and refusing it stopped every
		// passkey fill after the face had passed. That process is checked by Apple's signature
		// and its signed identifier, never by its name.
		guard AXUIElementGetPid(field, &owner) == .success, subrole == kAXSecureTextFieldSubrole,
			owner == prompt.pid || Self.isAppleAuthenticationUI(pid: owner) else {
			let ownerID = Self.signingIdentifier(pid: owner) ?? "unknown"
			let promptID = Self.signingIdentifier(pid: prompt.pid) ?? "unknown"
			Self.logger.notice("The Apple password prompt's field isn't a password field in a trusted process; not filling. field owner=\(ownerID, privacy: .public) prompt=\(promptID, privacy: .public) subrole=\(subrole ?? "none", privacy: .public)")
			return false
		}
		// In the prompt's own process, the checks for that kind of prompt; in Apple's sign-in UI,
		// the signature check it has just passed.
		if owner == prompt.pid {
			switch prompt.kind {
			case .localAuthenticationAgent: guard Self.isAppleAgent(pid: owner) else { return false }
			case .authenticationHelper: guard Self.isAppleHelper(pid: owner) else { return false }
			case .hostSheet: guard Self.isAppleSigned(pid: owner) else { return false }
			}
		}
		do {
			guard let password = try PasswordVault.password() else { return false }
			guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, password as CFString) == .success else {
				Self.logger.notice("The Apple password prompt's field wouldn't take the value; leaving it for you.")
				return false
			}
			var readable = false
			var nonEmpty = false
			var countValue: CFTypeRef?
			if AXUIElementCopyAttributeValue(field, "AXNumberOfCharacters" as CFString, &countValue) == .success {
				readable = true
				if let n = countValue as? Int { nonEmpty = n > 0 }
				else if let n = countValue as? NSNumber { nonEmpty = n.intValue > 0 }
			}
			guard !readable || nonEmpty else {
				Self.logger.notice("The Apple password prompt's field did not take the value; not submitting.")
				return false
			}
			Self.submit(prompt)
			Self.logger.notice("Apple password prompt filled after a face check.")
			return true
		} catch {
			Self.logger.error("Could not fill the Apple password prompt: \(error.localizedDescription, privacy: .public)")
			return false
		}
	}

	/// Presses the prompt's submit button (Unlock/AutoFill/OK), re-reading the prompt first
	/// because filling can rebuild Safari's sheet elements. Without one, the field's own
	/// confirm action. Never a posted Return key, which goes wherever the focus is.
	@discardableResult
	private static func submit(_ prompt: Prompt) -> Bool {
		let target = freshPrompt(prompt) ?? prompt
		if let button = defaultButton(in: target.window, buttons: target.buttons),
			AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
			logger.notice("Pressed the Apple password prompt's submit button.")
			return true
		}
		if let field = target.field, AXUIElementPerformAction(field, kAXConfirmAction as CFString) == .success {
			logger.notice("Confirmed the Apple password prompt's field.")
			return true
		}
		logger.notice("The Apple password prompt has no usable submit button; leaving it for you to submit.")
		return false
	}

	private static func freshPrompt(_ prompt: Prompt) -> Prompt? {
		let all = Self.prompts(matching: prompt)
		return all.first(where: { CFEqual($0.window, prompt.window) })
			?? all.first(where: {
				$0.pid == prompt.pid && $0.kind == prompt.kind && $0.field != nil && $0.texts == prompt.texts
			})
	}

	private static func isFocused(_ field: AXUIElement, systemWide: AXUIElement) -> Bool {
		var focused: CFTypeRef?
		guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
			let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
		return CFEqual(focused as! AXUIElement, field)
	}

	/// The prompt's submit button: the window's default button, a button marked
	/// as the default, or a button whose label is a known submit title (in the
	/// title, description or value; the LocalAuthentication UI exposes many button
	/// labels as descriptions).
	private static func defaultButton(in window: AXUIElement, buttons: [AXUIElement]) -> AXUIElement? {
		var collected = buttons
		if collected.isEmpty {
			walkPrompt(window, depth: 0) { element in
				if string(element, kAXRoleAttribute) == kAXButtonRole { collected.append(element) }
			}
		}
		for element in collected {
			if let label = buttonLabel(element), isSubmitLabel(label) { return element }
		}
		for element in collected {
			if string(element, kAXSubroleAttribute) == "AXDefaultButton" { return element }
			var flag: CFTypeRef?
			if AXUIElementCopyAttributeValue(element, "AXDefaultButton" as CFString, &flag) == .success {
				if let b = flag as? Bool, b { return element }
				else if let n = flag as? NSNumber, n.boolValue { return element }
			}
		}
		var def: CFTypeRef?
		if AXUIElementCopyAttributeValue(window, kAXDefaultButtonAttribute as CFString, &def) == .success,
			let def, CFGetTypeID(def) == AXUIElementGetTypeID() {
			return def as! AXUIElement
		}
		return nil
	}

	private static func isSubmitLabel(_ raw: String) -> Bool {
		var label = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		while let last = label.last, ".…".contains(last) { label.removeLast() }
		label = label.trimmingCharacters(in: .whitespaces)
		let known: Set<String> = ["ok", "autofill", "auto fill", "allow", "allow access", "allow once",
			"continue", "submit", "unlock", "enter password", "use password", "done", "fill",
			"modify settings", "modify configuration", "install software", "authenticate",
			"add helper", "turn on", "change", "sign in"]
		return known.contains(label) || label.contains("autofill")
	}

	private static var realHome: String {
		FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
	}

	private static func abbreviated(_ path: String) -> String {
		let home = realHome
		guard !home.isEmpty else { return path }
		if path == home { return "~" }
		let prefix = home.hasSuffix("/") ? home : home + "/"
		return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
	}

	// MARK: - Accessibility helpers

	/// Whether the window still exists: a closed window's element stops answering.
	/// Whether the window is on screen now: one of its process's on-screen windows has its frame.
	/// Window positions and sizes are readable without Screen Recording.
	private static func isOnScreen(_ window: AXUIElement) -> Bool {
		var pid: pid_t = 0
		guard AXUIElementGetPid(window, &pid) == .success,
			let frame = frame(of: window) else { return false }
		let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
			as? [[String: Any]] ?? []
		return listed.contains { info in
			guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
				let bounds = info[kCGWindowBounds as String] as? NSDictionary,
				let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
			return abs(rect.minX - frame.minX) < 3 && abs(rect.minY - frame.minY) < 3
				&& abs(rect.width - frame.width) < 3 && abs(rect.height - frame.height) < 3
		}
	}

	/// A window's frame in screen points, top left origin, as Core Graphics lists windows.
	private static func frame(of window: AXUIElement) -> CGRect? {
		var position: CFTypeRef?
		var size: CFTypeRef?
		guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
			AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
			let position, let size,
			CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
		var origin = CGPoint.zero
		var extent = CGSize.zero
		guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
			AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
		return CGRect(origin: origin, size: extent)
	}

	private static func isOpen(_ window: AXUIElement) -> Bool {
		var value: CFTypeRef?
		return AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &value) == .success
	}

	private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
		return value as? [AXUIElement] ?? []
	}

	private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
		var value: CFTypeRef?
		guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
		return value as? String
	}

	private static func buttonLabel(_ element: AXUIElement) -> String? {
		if let title = string(element, kAXTitleAttribute), !title.isEmpty { return title }
		if let description = string(element, kAXDescriptionAttribute), !description.isEmpty { return description }
		if let value = string(element, kAXValueAttribute), !value.isEmpty { return value }
		return nil
	}

	private static func walk(_ element: AXUIElement, depth: Int, _ visit: (AXUIElement) -> Void) {
		guard depth < 12 else { return }
		visit(element)
		for child in elements(element, kAXChildrenAttribute) { walk(child, depth: depth + 1, visit) }
	}

	private static func walkPrompt(_ element: AXUIElement, depth: Int, _ visit: (AXUIElement) -> Void) {
		guard depth < 16 else { return }
		if string(element, kAXRoleAttribute) == "AXWebArea" { return }
		visit(element)
		for child in elements(element, kAXChildrenAttribute) { walkPrompt(child, depth: depth + 1, visit) }
	}
}
