import Foundation

final class ModelSlot<Model>: @unchecked Sendable {
	private let lock = NSLock()
	private let loadLock = NSLock()
	private let load: () -> Model?
	private let idleLimit: TimeInterval
	private let leeway: DispatchTimeInterval
	private var value: Model?
	private var idleDeadline = DispatchTime.now()
	private var expiry: DispatchSourceTimer?

	init(load: @escaping () -> Model?, initial: Model? = nil, idleLimit: TimeInterval = 30,
		leeway: DispatchTimeInterval = .seconds(2)) {
		self.load = load
		self.idleLimit = idleLimit
		self.leeway = leeway
		self.value = initial
		if initial != nil { stampUse() }
	}

	deinit { expiry?.cancel() }

	private func stampUse() {
		idleDeadline = .now() + idleLimit
		guard expiry == nil else { return }
		let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
		timer.setEventHandler { [weak self] in self?.expireIfIdle() }
		timer.schedule(deadline: idleDeadline, leeway: leeway)
		expiry = timer
		timer.resume()
	}

	private func expireIfIdle() {
		let expired: Model? = lock.withLock {
			if DispatchTime.now() < idleDeadline {
				expiry?.schedule(deadline: idleDeadline, leeway: leeway)
				return nil
			}
			let expired = value
			value = nil
			expiry?.cancel()
			expiry = nil
			return expired
		}
		withExtendedLifetime(expired) {}
	}

	private func current() -> Model? {
		lock.withLock {
			if value != nil { stampUse() }
			return value
		}
	}

	private func loaded() -> Model? {
		if let model = current() { return model }
		return loadLock.withLock {
			if let model = current() { return model }
			guard let model = load() else { return nil }
			lock.withLock {
				value = model
				stampUse()
			}
			return model
		}
	}

	/// Calls the loader on demand; a caller retains the model while using it.
	func withModel<R>(_ body: (Model) throws -> R) rethrows -> R? {
		guard let model = loaded() else { return nil }
		return try body(model)
	}

	/// Reads a resident model without loading it or waiting on the loader.
	func ifLoaded<R>(_ body: (Model) throws -> R) rethrows -> R? {
		guard let model = current() else { return nil }
		return try body(model)
	}

	func preload() {
		_ = loaded()
	}
}
