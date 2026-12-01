import AppKit
import CoreGraphics

enum Keystrokes {
	enum PreparationError: LocalizedError {
		case emptyPassword, unsupportedControlCharacter, eventUnavailable, incompletePayload

		var errorDescription: String? {
			switch self {
			case .emptyPassword: tr("The saved account password is empty. Save it again in Settings.", "已保存的账户密码为空，请在设置中重新保存。")
			case .unsupportedControlCharacter:
				tr("This password contains a control character that Gaze cannot safely type. Use macOS authentication.",
					"该密码包含 Gaze 无法安全输入的控制字符。请使用 macOS 身份验证。")
			case .eventUnavailable: tr("Gaze could not prepare keyboard input. No password was submitted.", "Gaze 无法准备键盘输入，未提交密码。")
			case .incompletePayload: tr("The keyboard event could not hold the full password. Use macOS authentication.", "键盘事件无法容纳完整密码。请使用 macOS 身份验证。")
			}
		}
	}

	static func passwordEvents(
		_ password: String,
		makeSource: () -> CGEventSource? = { CGEventSource(stateID: .privateState) },
		makeEvent: (CGEventSource, CGKeyCode, Bool) -> CGEvent? = {
			CGEvent(keyboardEventSource: $0, virtualKey: $1, keyDown: $2)
		}
	) throws -> [CGEvent] {
		guard !password.isEmpty else { throw PreparationError.emptyPassword }
		guard !password.unicodeScalars.contains(where: {
			$0.value < 0x20 || (0x7F...0x9F).contains($0.value)
		}) else { throw PreparationError.unsupportedControlCharacter }
		guard let source = makeSource(),
			let textDown = makeEvent(source, 0, true),
			let textUp = makeEvent(source, 0, false),
			let returnDown = makeEvent(source, 36, true),
			let returnUp = makeEvent(source, 36, false)
		else { throw PreparationError.eventUnavailable }

		let events = [textDown, textUp, returnDown, returnUp]
		for event in events {
			event.flags = []
			event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
		}
		var characters = Array(password.utf16)
		textDown.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: &characters)
		var copied = [UniChar](repeating: 0, count: characters.count)
		var copiedCount = 0
		textDown.keyboardGetUnicodeString(
			maxStringLength: copied.count, actualStringLength: &copiedCount, unicodeString: &copied)
		guard copiedCount == characters.count, copied == characters else {
			throw PreparationError.incompletePayload
		}
		return events
	}

	/// Wipes the focused field before the password goes in.
	///
	/// A Space pressed to retry lands in the password box; typing after it would prepend
	/// it to the password. ⌘→ to the end, then ⌘⌫ back to the start — positional keys,
	/// so layout-independent (unlike ⌘A). Real ⌘ presses, so every event stays bare.
	static func clearFieldEvents(
		makeSource: () -> CGEventSource? = { CGEventSource(stateID: .privateState) },
		makeEvent: (CGEventSource, CGKeyCode, Bool) -> CGEvent? = {
			CGEvent(keyboardEventSource: $0, virtualKey: $1, keyDown: $2)
		}
	) throws -> [CGEvent] {
		let command: CGKeyCode = 0x37
		let rightArrow: CGKeyCode = 0x7C
		let delete: CGKeyCode = 0x33
		guard let source = makeSource(),
			let commandDown = makeEvent(source, command, true),
			let rightDown = makeEvent(source, rightArrow, true),
			let rightUp = makeEvent(source, rightArrow, false),
			let commandUp = makeEvent(source, command, false),
			let commandDownAgain = makeEvent(source, command, true),
			let deleteDown = makeEvent(source, delete, true),
			let deleteUp = makeEvent(source, delete, false),
			let commandUpAgain = makeEvent(source, command, false)
		else { throw PreparationError.eventUnavailable }

		let events = [commandDown, rightDown, rightUp, commandUp,
			commandDownAgain, deleteDown, deleteUp, commandUpAgain]
		for event in events {
			event.flags = []
			event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
		}
		return events
	}
}
