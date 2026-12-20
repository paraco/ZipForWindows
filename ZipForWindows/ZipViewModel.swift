import Foundation
import AppKit

/// 압축 작업의 상태(아래 패널이 보여 준다).
@MainActor
final class ZipViewModel: ObservableObject {
    static let shared = ZipViewModel()

    /// 실패 화면에 쓰는 정보. `saveFolder` 는 저장 폴더 문제일 때만 값이 있다(다른 폴더를 고르면 해결되는 경우).
    struct ZipFailure {
        let message: String
        let saveFolder: URL?
    }

    enum State {
        case idle
        case working(ZipProgress)
        case finished(ZipReport)
        case failed(ZipFailure)
        case cancelled
    }

    /// 압축을 실제로 하는 함수(시험에서 바꿔 끼운다).
    typealias Runner = @Sendable ([URL], ZipOptions, @escaping @Sendable (ZipProgress) -> Void) throws -> ZipReport

    /// 상태가 바뀌었는지만 보는 값(전환 애니메이션용).
    enum Phase: Equatable { case idle, working, finished, failed, cancelled }

    @Published private(set) var state: State = .idle
    /// 작업 중에 새 압축을 시작하려 할 때의 안내(대기열은 만들지 않는다).
    @Published private(set) var busyNotice: String?
    /// 바로 전에 끝낸 결과(대기 화면에서 요약으로 보여 준다).
    @Published private(set) var lastReport: ZipReport?
    /// 작업을 시작한 시각(남은 시간 추정용).
    private(set) var startedAt = Date()

    private var task: Task<Void, Never>?
    private let runner: Runner

    init(runner: @escaping Runner = { urls, options, progress in
        try ZipBuilder().build(inputs: urls, options: options, progress: progress)
    }) {
        self.runner = runner
    }

    var phase: Phase {
        switch state {
        case .idle: return .idle
        case .working: return .working
        case .finished: return .finished
        case .failed: return .failed
        case .cancelled: return .cancelled
        }
    }

    var isWorking: Bool {
        if case .working = state { return true }
        return false
    }

    /// 압축을 시작한다. 작업 중이면 시작하지 않고 안내를 띄운다. 시작했으면 true.
    @discardableResult
    func start(_ urls: [URL], options: ZipOptions = ZipOptions()) -> Bool {
        guard !urls.isEmpty else { return false }
        if isWorking {
            busyNotice = String(localized: "Compression is in progress. Please drop again when it finishes.")
            return false
        }
        busyNotice = nil
        startedAt = Date()
        state = .working(ZipProgress(current: String(localized: "Preparing…"), done: 0, total: 0))
        let runner = self.runner
        let progress: @Sendable (ZipProgress) -> Void = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.isWorking else { return }
                self.state = .working(p)
            }
        }
        task = Task.detached(priority: .userInitiated) {
            let result: Result<ZipReport, Error>
            do { result = .success(try runner(urls, options, progress)) }
            catch { result = .failure(error) }
            await MainActor.run {
                self.busyNotice = nil
                switch result {
                case .success(let r):
                    self.lastReport = r
                    self.state = .finished(r)
                case .failure(let e):
                    if case ZipError.cancelled = e { self.state = .cancelled }
                    else { self.state = .failed(ZipFailure(message: e.localizedDescription, saveFolder: (e as? ZipError)?.outputFolderURL)) }
                }
                self.task = nil
            }
        }
        return true
    }

    /// 작업 취소를 요청한다. 실제 정리(.part 삭제)는 빌더가 하고, 끝나면 상태가 `.cancelled` 가 된다.
    func cancel() {
        task?.cancel()
    }

    /// 오류·취소·완료 화면을 닫고 대기 상태로. 작업 중에는 하지 않는다.
    func reset() {
        guard !isWorking else { return }
        busyNotice = nil
        state = .idle
    }

    /// 작업을 취소하고(.part 는 빌더가 지운다) 끝날 때까지 기다린다.
    func cancelAndWait() async {
        guard let task else { return }
        task.cancel()
        await task.value
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Quick Look 으로 zip 미리보기(`qlmanage -p`). 창은 사용자가 닫는다.
    func quickLook(_ url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        p.arguments = ["-p", url.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}
