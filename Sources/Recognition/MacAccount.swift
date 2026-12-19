import AppKit
import OpenDirectory

/// The Mac account Gaze runs in: the name and picture the login window shows for it.
///
/// Read from this Mac's own user directory. Nothing is sent anywhere, and a Mac with no
/// account picture simply has none here.
enum MacAccount {
	/// The full name, as the login window shows it.
	static var fullName: String { NSFullUserName().trimmingCharacters(in: .whitespaces) }

	/// The first name, for a greeting. The short account name when there is no full name.
	static var firstName: String {
		let full = fullName
		guard !full.isEmpty else { return NSUserName() }
		if let given = PersonNameComponentsFormatter().personNameComponents(from: full)?.givenName, !given.isEmpty {
			return given
		}
		return full.components(separatedBy: " ").first ?? full
	}

	/// The account picture, read once.
	@MainActor static let picture: NSImage? = {
		guard
			let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeLocalNodes)),
			let record = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(),
				attributes: [kODAttributeTypeJPEGPhoto, kODAttributeTypePicture])
		else { return nil }
		if let data = (try? record.values(forAttribute: kODAttributeTypeJPEGPhoto))?.first as? Data,
			let image = NSImage(data: data) {
			return image
		}
		if let path = (try? record.values(forAttribute: kODAttributeTypePicture))?.first as? String {
			return NSImage(contentsOfFile: path)
		}
		return nil
	}()
}
