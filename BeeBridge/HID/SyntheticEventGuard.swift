import Foundation

// MARK: - SyntheticEventGuard

/// Thread-local flag that prevents the inject→capture→inject infinite loop.
///
/// When InputInjector posts a synthetic CGEvent, the local CGEventTap will also
/// see that event. Without this guard, the tap would forward it over BLE again,
/// the remote Mac would inject it, BLE would carry it back, and so on forever.
///
/// Usage:
///   SyntheticEventGuard.begin()
///   CGEventPost(...)
///   SyntheticEventGuard.end()
///
/// In the tap callback:
///   guard !SyntheticEventGuard.isInjecting else { return Unmanaged.passRetained(event) }
enum SyntheticEventGuard {

    private static let key: pthread_key_t = {
        var k = pthread_key_t()
        pthread_key_create(&k, nil)
        return k
    }()

    /// True if this thread is currently inside an injection block.
    static var isInjecting: Bool {
        pthread_getspecific(key) != nil
    }

    /// Mark the start of an injection sequence on the calling thread.
    static func begin() {
        // Use a non-nil pointer value as a sentinel; actual value doesn't matter.
        pthread_setspecific(key, UnsafeRawPointer(bitPattern: 1))
    }

    /// Mark the end of an injection sequence on the calling thread.
    static func end() {
        pthread_setspecific(key, nil)
    }
}
