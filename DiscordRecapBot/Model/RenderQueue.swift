import Foundation

/// Draws one slide at a time, in the order asked: posted stage slides and `!recap` replies share one queue, so the Mac
/// never draws two at once however many requests come in.
final class RenderQueue {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Runs `work` once everything queued before it has finished.
    func run<T>(_ work: () async -> T) async -> T {
        if isBusy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isBusy = true
        }
        defer {
            // Hands the turn straight to the next in line, so nothing slips in between.
            if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
        }
        return await work()
    }
}
