import XCTest
@testable import GotifyCore

final class ResumeOnceTests: XCTestCase {
    struct Closed: Error {}

    func testOnlyFirstResumeTakesEffect() async throws {
        let value: Int = try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            once.resume(with: .success(1))
            once.resume(with: .failure(Closed()))
            once.resume(with: .success(2))
        }
        XCTAssertEqual(value, 1)
    }

    func testConcurrentResumesDoNotTrap() async throws {
        for _ in 0..<200 {
            _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = ResumeOnce(continuation)
                DispatchQueue.concurrentPerform(iterations: 8) { i in
                    once.resume(with: i.isMultiple(of: 2) ? .success(()) : .failure(Closed()))
                }
            }
        }
    }
}
