import Darwin
import Foundation

/// A private socket that only one signed program may talk to.
///
/// The same rules as the browser approval socket: the folder belongs to this user and no one
/// else may enter it, the socket is this user's alone, and every connection is checked
/// against the caller's code signature (its identifier and Gaze's own team) before a byte of
/// it is read. One request, one answer, then the connection closes.
final class AutofillSocketListener: @unchecked Sendable {
	private let source: DispatchSourceRead
	private let path: String
	private let capacity = DispatchSemaphore(value: 4)

	/// `folder` must be this user's own, or is made so; `peer` is the signing identifier the
	/// caller must carry, with Gaze's team.
	init(folder: URL, name: String, peer: String,
		handler: @escaping @Sendable (AutofillRequest) async -> AutofillResponse) throws {
		guard name == "autofill.sock" else { throw BrowserBridgeError.invalidRequest }
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		var folderInfo = stat()
		guard lstat(folder.path, &folderInfo) == 0, folderInfo.st_uid == geteuid(),
			(folderInfo.st_mode & S_IFMT) == S_IFDIR, (folderInfo.st_mode & 0o022) == 0 else {
			throw BrowserBridgeError.untrustedPeer
		}
		path = folder.appendingPathComponent(name).path
		var existing = stat()
		if lstat(path, &existing) == 0 {
			guard existing.st_uid == geteuid(), (existing.st_mode & S_IFMT) == S_IFSOCK else { throw BrowserBridgeError.untrustedPeer }
			let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
			defer { if probe >= 0 { Darwin.close(probe) } }
			var address = try BrowserSocket.address(path)
			let active = withUnsafePointer(to: &address) { pointer in
				pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
			}
			guard !active, errno == ECONNREFUSED else { throw BrowserBridgeError.unavailable }
			guard unlink(path) == 0 else { throw BrowserBridgeError.unavailable }
		}
		let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
		guard descriptor >= 0 else { throw BrowserBridgeError.unavailable }
		var initialized = false
		defer { if !initialized { Darwin.close(descriptor) } }
		var address = try BrowserSocket.address(path)
		let bound = withUnsafePointer(to: &address) { pointer in
			pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
		}
		guard bound else { throw BrowserBridgeError.unavailable }
		let boundPath = path
		defer { if !initialized { unlink(boundPath) } }
		guard chmod(path, 0o600) == 0, Darwin.listen(descriptor, 4) == 0,
			fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw BrowserBridgeError.unavailable }
		source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .global(qos: .userInitiated))
		let capacity = self.capacity
		source.setEventHandler {
			while true {
				let incoming = Darwin.accept(descriptor, nil, nil)
				if incoming < 0 { if errno == EINTR { continue }; return }
				let connection = BrowserSocket(descriptor: incoming)
				guard capacity.wait(timeout: .now()) == .success else { connection.close(); continue }
				DispatchQueue.global(qos: .userInitiated).async {
					let timeout = DispatchWorkItem { connection.close() }
					DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: timeout)
					defer {
						timeout.cancel()
						connection.close()
						capacity.signal()
					}
					do {
						try connection.verifyPeer(identifier: peer)
						let request = try connection.read(AutofillRequest.self)
						let done = DispatchSemaphore(value: 0)
						let task = Task {
							defer { done.signal() }
							let response = await handler(request)
							guard !Task.isCancelled else { return }
							try? connection.send(response)
						}
						let deadline = ContinuousClock.now.advanced(by: .seconds(90))
						// A caller that hangs up cancels the work: the face check stops and nothing
						// is released into a closed connection.
						while done.wait(timeout: .now() + 0.15) != .success {
							if !connection.isConnected || ContinuousClock.now >= deadline { task.cancel(); break }
						}
					} catch { connection.close() }
				}
			}
		}
		let path = self.path
		source.setCancelHandler { Darwin.close(descriptor); unlink(path) }
		initialized = true
		source.resume()
	}

	func stop() { source.cancel() }

	deinit { source.cancel() }

	/// Where the browser's helper finds Gaze.
	static var browserFolder: URL {
		URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gaze-browser", isDirectory: true)
	}
}
