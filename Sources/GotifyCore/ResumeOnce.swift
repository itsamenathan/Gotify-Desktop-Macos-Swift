import Foundation

/// Wraps a checked continuation so only the first resume takes effect.
/// Some Foundation callbacks, such as `URLSessionWebSocketTask.sendPing`'s
/// pong handler, can fire more than once (for example, again with an error
/// when the socket is cancelled), and resuming a continuation twice traps.
public final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    public init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    public func resume(with result: Result<T, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
