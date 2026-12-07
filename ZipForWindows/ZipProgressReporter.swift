import Foundation

/// 진행 콜백을 간격(기본 0.1초)으로 줄여 부르고, 바이트 값이 줄지 않게 한다. 마지막 호출은 항상 나간다.
nonisolated final class ZipProgressReporter {
    let callback: (@Sendable (ZipProgress) -> Void)?
    let interval: TimeInterval
    let bytesTotal: UInt64
    let entryTotal: Int
    private var lastTime: TimeInterval = -1
    private var lastBytes: UInt64 = 0
    private var bytesBase: UInt64 = 0
    private var current = ""
    private var done = 0

    init(callback: (@Sendable (ZipProgress) -> Void)?, interval: TimeInterval, bytesTotal: UInt64, entryTotal: Int) {
        self.callback = callback; self.interval = interval
        self.bytesTotal = bytesTotal; self.entryTotal = entryTotal
    }

    func startEntry(_ name: String, done: Int) {
        current = name; self.done = done
        emit(bytes: bytesBase, force: false)
    }
    func chunk(_ soFar: UInt64) { emit(bytes: bytesBase + soFar, force: false) }
    func finishEntry(_ usize: UInt64) { bytesBase += usize }
    func finish() {
        current = ""; done = entryTotal
        emit(bytes: bytesTotal, force: true)
    }

    private func emit(bytes: UInt64, force: Bool) {
        guard let callback else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !force, lastTime >= 0, now - lastTime < interval { return }
        lastTime = now
        let b = min(max(bytes, lastBytes), bytesTotal)
        lastBytes = b
        callback(ZipProgress(current: current, done: done, total: entryTotal, bytesDone: b, bytesTotal: bytesTotal))
    }
}
