import AppKit

/// System sleep and wake notifications for the macOS hosts.
/// NSWorkspace posts willSleepNotification just before the system
/// suspends and didWakeNotification after it resumes, so a product learns
/// to save state and pause work before the system goes down, and to
/// continue deferred work after it wakes.
public final class RivetPowerEvents: @unchecked Sendable {
    public typealias SleepWakeHandler = (Bool) -> Void

    /// sleeping: true when the system is about to suspend (save state
    /// now), false when it has resumed.
    private var handler: SleepWakeHandler?
    private var observers: [NSObjectProtocol] = []
    private let lock = NSLock()

    public static func available() -> Bool { true }

    public init() {}

    deinit {
        lock.lock()
        let pending = observers
        observers = []
        lock.unlock()
        NotificationCenter.default.removeObserver(pending)
    }

    /// The handler runs on the main thread (NSWorkspace posts on it, and
    /// the observer is registered on the main operation queue).
    public func setSleepWakeHandler(_ handler: @escaping SleepWakeHandler) {
        lock.lock()
        let alreadySubscribed = !observers.isEmpty
        self.handler = handler
        lock.unlock()
        if alreadySubscribed { return }
        let center = NSWorkspace.shared.notificationCenter
        var registered: [NSObjectProtocol] = []
        registered.append(center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.deliver(true) })
        registered.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.deliver(false) })
        lock.lock()
        observers = registered
        lock.unlock()
    }

    private func deliver(_ sleeping: Bool) {
        lock.lock()
        let handler = handler
        lock.unlock()
        if let handler = handler {
            handler(sleeping)
        }
    }
}
