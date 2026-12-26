import Foundation

struct ActivityPolicy {
    enum Surface { case popover, window }
    var visible: Set<Surface> = []
    var sleeping = false
    var displayAsleep = false
    var lowPower = false
    private static let retryDelays: [TimeInterval] = [2, 8, 30, 120]
    private var retries = retryDelays[...]

    var refreshInterval: TimeInterval? {
        guard !sleeping, !displayAsleep, !visible.isEmpty else { return nil }
        return lowPower ? 120 : 45
    }

    mutating func nextRetry() -> TimeInterval? {
        guard !sleeping else { return nil }
        return retries.popFirst()
    }

    mutating func resetRetries() {
        retries = Self.retryDelays[...]
    }
}

/// Pace RFCOMM commands without scheduling a trailing wakeup after the last write.
@MainActor
final class CommandQueue {
    private var frames: [BMAPFrame] = []
    private var pending: DispatchWorkItem?
    private var earliestWrite = DispatchTime.now()
    private let write: (BMAPFrame) -> Void

    init(write: @escaping (BMAPFrame) -> Void) {
        self.write = write
    }

    func enqueue(_ frame: BMAPFrame) {
        if frame.op == .get {
            if frames.contains(frame) { return }
            frames.append(frame)
        } else {
            // Interactive commands jump ahead of discovery reads. Preserve write order.
            let index = frames.firstIndex { $0.op == .get } ?? frames.endIndex
            frames.insert(frame, at: index)
        }
        drain()
    }

    func reset() {
        pending?.cancel()
        pending = nil
        frames.removeAll()
        earliestWrite = .now()
    }

    private func drain() {
        guard pending == nil, !frames.isEmpty else { return }
        if DispatchTime.now() < earliestWrite {
            let item = DispatchWorkItem { [weak self] in
                self?.pending = nil
                self?.drain()
            }
            pending = item
            DispatchQueue.main.asyncAfter(deadline: earliestWrite, execute: item)
            return
        }
        earliestWrite = .now() + .milliseconds(35)
        write(frames.removeFirst())
        if !frames.isEmpty { drain() }
    }
}
