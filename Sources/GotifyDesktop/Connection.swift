import Foundation
import GotifyCore

@MainActor final class Connection {
    private(set) var generation = UUID()
    private var task: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?

    private var attempts = 0
    var jitter: (ClosedRange<Double>) -> Double = { Double.random(in: $0) }
    var sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    func connected() { attempts = 0 }

    func retry(report: (Int, TimeInterval) -> Void) async throws {
        attempts += 1
        let maximum = min(60.0, pow(2.0, Double(min(attempts, 6))))
        let delay = jitter(maximum * 0.5...maximum)
        report(attempts, delay)
        try await sleep(delay)
    }

    func stop() {
        attempts = 0
        generation = UUID()
        task?.cancel()
        task = nil
        closeSocket()
    }

    func closeSocket() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    func start(_ run: @escaping (UUID) async -> Void) {
        stop()
        let id = generation
        task = Task { await run(id) }
    }

    func open(_ client: GotifyAPI, id: UUID) async throws -> URLSessionWebSocketTask {
        guard generation == id else { throw CancellationError() }
        let ws = try client.webSocket()
        socket = ws
        ws.resume()
        try await ping(ws, timeout: 15)
        guard generation == id else { throw CancellationError() }
        return ws
    }

    func heartbeat(_ ws: URLSessionWebSocketTask, id: UUID, activity: () -> Void) async {
        while !Task.isCancelled && generation == id {
            do {
                try await sleep(30)
                try await ping(ws, timeout: 15)
                guard generation == id, !Task.isCancelled else { return }
                activity()
            } catch {
                ws.cancel(with: .goingAway, reason: nil)
                return
            }
        }
    }

    func ping(_ ws: URLSessionWebSocketTask, timeout: TimeInterval) async throws {
        // Cancelling the socket on timeout also makes an outstanding receive fail.
        let timer = Task {
            try? await sleep(timeout)
            if !Task.isCancelled { ws.cancel(with: .goingAway, reason: nil) }
        }
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            // The pong handler can be called again with an error when the socket is
            // cancelled, so only its first call may resume the continuation.
            let once = ResumeOnce(continuation)
            ws.sendPing { error in
                once.resume(with: error.map { .failure($0) } ?? .success(()))
            }
        }
    }

}
