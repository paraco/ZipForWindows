import Foundation
import AppKit

nonisolated struct TargetItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool
    /// 경로 비교 열쇠(링크 풀기·대소문자 무시·NFC). `PathKey` 참고.
    let key: String
    var parentPath: String { url.deletingLastPathComponent().path }

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = isDirectory
        self.key = PathKey.key(url)
    }
}

enum SaveKind: String, CaseIterable, Identifiable {
    case source, current, desktop, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .source: return String(localized: "Source Folder")
        case .current: return String(localized: "Current Folder")
        case .desktop: return String(localized: "Desktop")
        case .custom: return String(localized: "Other Location…")
        }
    }
}

/// 크기 계산 상태. 계산에 실패한 것은 0 바이트가 아니라 "계산 못 함" 으로 둔다.
enum SizeState: Equatable {
    case calculating
    case known(UInt64)
    case unavailable
}

/// 오른쪽 "압축 대상" 칸의 상태.
@MainActor
final class TargetListModel: ObservableObject {
    static let shared = TargetListModel(isLocked: { ZipViewModel.shared.isWorking })

    @Published private(set) var items: [TargetItem] = []
    @Published var selection: Set<URL> = []
    @Published private(set) var sizes: [URL: SizeState] = [:]
    @Published private(set) var notice: String?
    @Published var customName: String?          // nil 이면 기본 이름
    @Published var saveKind: SaveKind = .source
    @Published var customDirectory: URL?
    /// 만들 zip 경로 미리보기. 대상·이름·저장 위치가 바뀔 때만 `refreshPreview` 로 다시 계산해 저장한다(화면 그리기마다 디스크를 보지 않는다).
    @Published private(set) var preview: (url: URL, collided: Bool)?

    private let isLocked: @MainActor () -> Bool
    /// 저장 폴더를 고르는 함수(취소하면 nil). 시험에서 바꿔 끼운다.
    private let folderPicker: @MainActor () -> URL?
    private var noticeTask: Task<Void, Never>?

    init(isLocked: @escaping @MainActor () -> Bool = { false },
         folderPicker: @escaping @MainActor () -> URL? = TargetListModel.pickFolderWithPanel) {
        self.isLocked = isLocked
        self.folderPicker = folderPicker
    }

    var urls: [URL] { items.map(\.url) }

    // MARK: 추가·빼기

    /// 항목을 더한다. 링크·사라진 항목·중복은 넣지 않고 이유를 알린다. 이미 든 폴더의 하위 항목은 거절하고, 상위 폴더는 하위 항목을 대신한다.
    /// 반환: 새로 들어간 개수.
    @discardableResult
    func add(_ urls: [URL]) -> Int {
        if isLocked() {
            showNotice(String(localized: "Compression is in progress. Please drop again when it finishes."))
            return 0
        }
        var added = 0
        var duplicates = 0
        var messages: [String] = []
        func note(_ m: String) { if !messages.contains(m) { messages.append(m) } }

        for raw in urls {
            let url = raw.standardizedFileURL
            let name = url.lastPathComponent
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                note(String(localized: "Links are not added to the archive ('\(name)')"))
                continue
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
                note(String(localized: "'\(name)' could not be found"))
                continue
            }
            let key = PathKey.key(url)
            if items.contains(where: { $0.key == key }) { duplicates += 1; continue }
            if let parent = items.first(where: { $0.isDirectory && key.hasPrefix(PathKey.prefix($0.key)) }) {
                note(String(localized: "Already included in '\(parent.name)'"))
                continue
            }
            let covered = items.filter { $0.key.hasPrefix(PathKey.prefix(key)) }
            if !covered.isEmpty {
                let ids = Set(covered.map(\.url))
                items.removeAll { ids.contains($0.url) }
                selection.subtract(ids)
                for id in ids { sizes[id] = nil }
                note(String(localized: "'\(name)' replaces the items inside it (\(covered.count))"))
            }
            items.append(TargetItem(url: url, isDirectory: isDir.boolValue))
            added += 1
            computeSize(of: url)
        }
        if duplicates == 1 { note(String(localized: "Already in the list")) }
        else if duplicates > 1 { note(String(localized: "Skipped \(duplicates) items already in the list")) }
        if !messages.isEmpty { showNotice(messages.joined(separator: " · ")) }
        return added
    }

    func remove(_ ids: Set<URL>) {
        guard !ids.isEmpty else { return }
        if isLocked() {
            showNotice(String(localized: "Compression is in progress. Please change this when it finishes."))
            return
        }
        items.removeAll { ids.contains($0.url) }
        selection.subtract(ids)
        for id in ids { sizes[id] = nil }
        if items.isEmpty { customName = nil }   // 대상을 다 비우면 직접 적은 이름도 지운다
    }

    func removeAll() {
        remove(Set(items.map(\.url)))
    }

    // MARK: 알림

    private func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    // MARK: 크기(백그라운드 계산)

    private func computeSize(of url: URL) {
        sizes[url] = .calculating
        Task { [weak self] in
            let n = await Task.detached(priority: .utility) { Self.measure(url) }.value
            guard let self, self.items.contains(where: { $0.url == url }) else { return }
            self.sizes[url] = n.map { .known($0) } ?? .unavailable
        }
    }

    /// 압축에 실제로 들어갈 파일의 크기 합. `.DS_Store`·`._*`·`__MACOSX` 와 링크는 zip 과 같게 뺀다. 읽지 못하면 nil.
    nonisolated static func measure(_ url: URL) -> UInt64? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return nil }
            return UInt64(max(0, size))
        }
        var total: UInt64 = 0
        var failed = false
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                    errorHandler: { _, _ in failed = true; return true }) else { return nil }
        for case let f as URL in e {
            let name = f.lastPathComponent
            if name == "__MACOSX" { e.skipDescendants(); continue }
            if name == ".DS_Store" || name.hasPrefix("._") { continue }
            let v = try? f.resourceValues(forKeys: Set(keys))
            if v?.isSymbolicLink == true { e.skipDescendants(); continue }
            if v?.isRegularFile == true { total += UInt64(max(0, v?.fileSize ?? 0)) }
        }
        return failed ? nil : total
    }

    /// 모든 항목의 크기 상태: 하나라도 계산 중이면 계산 중, 하나라도 못 구하면 못 구함, 아니면 합.
    var totalState: SizeState {
        guard !items.isEmpty else { return .known(0) }
        var sum: UInt64 = 0
        var unavailable = false
        for i in items {
            switch sizes[i.url] ?? .calculating {
            case .calculating: return .calculating
            case .unavailable: unavailable = true
            case .known(let n): sum += n
            }
        }
        return unavailable ? .unavailable : .known(sum)
    }

    // MARK: 이름·저장 위치

    /// 기본 이름: 대상이 하나면 그 이름, 여럿이면 지금 왼쪽 폴더 이름(루트나 빈 이름이면 `Archive` — 한국어 화면에서는 `압축`).
    func defaultName(currentFolder: URL) -> String {
        if items.count == 1 { return items[0].name }
        let n = currentFolder.lastPathComponent
        return (n.isEmpty || n == "/") ? String(localized: "Archive") : n
    }

    func effectiveName(currentFolder: URL) -> String {
        customName ?? defaultName(currentFolder: currentFolder)
    }

    func outputDirectory(currentFolder: URL) -> URL? {
        switch saveKind {
        case .source: return nil     // 첫 항목의 상위 폴더(ZipBuilder 기본값)
        case .current: return currentFolder
        case .desktop: return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        case .custom: return customDirectory
        }
    }

    /// 저장 폴더를 새로 고른다. 고르면 `customDirectory` 와 `saveKind = .custom` 을 바꾸고 true.
    /// 취소하면 아무것도 바꾸지 않고 false(이미 `.custom` 이어도 창은 다시 연다).
    @discardableResult
    func chooseCustomDirectory() -> Bool {
        guard let dir = folderPicker() else {
            objectWillChange.send()   // Picker 가 이전 선택으로 다시 그려지게
            return false
        }
        customDirectory = dir
        saveKind = .custom
        return true
    }

    /// 기본 폴더 고르기 창(NSOpenPanel).
    static func pickFolderWithPanel() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose a folder to save the zip in")
        return panel.runModal() == .OK ? panel.url : nil
    }

    func options(currentFolder: URL) -> ZipOptions {
        ZipOptions(
            outputDirectory: outputDirectory(currentFolder: currentFolder),
            baseName: ZipBuilder.cleanBaseName(effectiveName(currentFolder: currentFolder)))
    }

    /// 미리보기를 다시 계산해 `preview` 에 저장한다. `collided` 는 같은 이름이 있어 번호가 붙는 경우.
    func refreshPreview(currentFolder: URL) {
        guard !items.isEmpty else { preview = nil; return }
        let opts = options(currentFolder: currentFolder)
        let actual = ZipBuilder.outputURL(for: urls, options: opts)
        let wanted = ZipBuilder.cleanBaseName(opts.baseName ?? "") + ".zip"
        preview = (actual, actual.lastPathComponent != wanted)
    }

    // MARK: ⌘O

    func chooseFiles(startingAt folder: URL? = nil) {
        if isLocked() {
            showNotice(String(localized: "Compression is in progress. Please choose again when it finishes."))
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose files or folders to add to the compression list")
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK { add(panel.urls) }
    }
}
