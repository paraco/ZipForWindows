import Foundation
import AppKit
import SwiftUI

/// 왼쪽 탐색 칸의 상태: 지금 폴더, 기록, 선택, 정렬, 숨김 표시, 검색.
@MainActor
final class BrowserModel: ObservableObject {
    static let shared = BrowserModel()
    static let lastFolderKey = "zfw.lastFolder"

    enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var currentURL: URL
    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var visibleItems: [FileItem] = []
    @Published private(set) var totalCount = 0
    @Published var selection: Set<URL> = []

    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\.name)] {
        didSet { refilter() }
    }
    @Published var showHidden = false {
        didSet { refilter() }
    }
    @Published var searchText = "" {
        didSet { refilter() }
    }

    private var allItems: [FileItem] = []
    private var backStack: [URL] = []
    private var forwardStack: [URL] = []
    private let defaults: UserDefaults
    private(set) var loadTask: Task<Void, Never>?
    private var generation = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadWork: DispatchWorkItem?

    init(start: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var initial = FileManager.default.homeDirectoryForCurrentUser
        if let start {
            initial = start
        } else if let saved = defaults.string(forKey: Self.lastFolderKey) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: saved, isDirectory: &isDir), isDir.boolValue {
                initial = URL(fileURLWithPath: saved, isDirectory: true)
            }
        }
        currentURL = Self.normalized(initial)
        load()
        startWatching()
    }

    deinit { watcher?.cancel() }

    /// 폴더 URL 을 하나의 꼴(끝 슬래시 있음)로 맞춘다. 위로 갈 때 생기는 끝 슬래시 차이로 같은 폴더가 다른 값이 되지 않게.
    static func normalized(_ url: URL) -> URL {
        URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
    }

    // MARK: 이동

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { currentURL.path != "/" }

    func go(to url: URL, recordHistory: Bool = true) {
        let target = Self.normalized(url)
        guard target.path != currentURL.path else { return }
        if recordHistory {
            backStack.append(currentURL)
            forwardStack.removeAll()
        }
        currentURL = target
        selection = []
        searchText = ""
        allItems = []
        visibleItems = []
        totalCount = 0
        loadState = .loading
        defaults.set(target.path, forKey: Self.lastFolderKey)
        load()
        startWatching()
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(currentURL)
        go(to: prev, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(currentURL)
        go(to: next, recordHistory: false)
    }

    func goUp() {
        guard canGoUp else { return }
        go(to: currentURL.deletingLastPathComponent())
    }

    /// 선택한 폴더 하나로 들어간다(⌘↓, 두 번 누르기).
    func enterSelection() {
        let dirs = visibleItems.filter { selection.contains($0.url) && $0.isDirectory }
        if dirs.count == 1 { go(to: dirs[0].url) }
    }

    func enter(_ item: FileItem) {
        if item.isDirectory { go(to: item.url) }
    }

    // MARK: 읽기

    /// 지금 폴더를 백그라운드에서 다시 읽는다(수천 개여도 화면이 멈추지 않는다).
    func load() {
        generation += 1
        let gen = generation
        let url = currentURL
        if allItems.isEmpty { loadState = .loading }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let result: Result<[FileItem], Error> = await Task.detached(priority: .userInitiated) {
                Result { try FileItem.readDirectory(url) }
            }.value
            guard let self, gen == self.generation else { return }
            switch result {
            case .success(let items):
                self.allItems = items
                self.loadState = .loaded
            case .failure(let error):
                self.allItems = []
                self.loadState = .failed(error.localizedDescription)
            }
            self.refilter()
        }
    }

    /// 시험용: 읽기가 끝날 때까지 기다린다.
    func waitForLoad() async {
        await loadTask?.value
    }

    // MARK: 거르기·정렬

    /// 폴더를 먼저, 그 안에서 정렬 기준대로. `.DS_Store` 는 언제나 감춘다.
    private func refilter() {
        var items = allItems.filter { $0.name != ".DS_Store" }
        if !showHidden { items = items.filter { !$0.isHidden } }
        let q = searchText.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { items = items.filter { $0.name.localizedCaseInsensitiveContains(q) } }
        let dirs = items.filter(\.isDirectory).sorted(using: sortOrder)
        let files = items.filter { !$0.isDirectory }.sorted(using: sortOrder)
        visibleItems = dirs + files
        totalCount = items.count
        selection = selection.intersection(Set(visibleItems.map(\.url)))
    }

    func toggleHidden() { showHidden.toggle() }

    // MARK: 폴더 감시

    private func startWatching() {
        watcher?.cancel()
        watcher = nil
        let fd = open(currentURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .extend], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.load() }
        }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// 창이 다시 활성화될 때(볼륨 변화 등) 새로고침.
    func reloadIfNeeded() { load() }
}
