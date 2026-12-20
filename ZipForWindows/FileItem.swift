import Foundation
import AppKit

/// 탐색 목록의 한 줄.
nonisolated struct FileItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool      // 폴더(패키지는 파일로 본다). 폴더로 가는 링크도 폴더로 본다
    let isSymlink: Bool
    let isHidden: Bool
    let modDate: Date?
    let size: Int64?           // 폴더·패키지는 nil
    let kind: String
    /// Windows 에서 이름이 바뀌는 이유(NFC 정규화만 일어나는 경우는 넣지 않는다). 비어 있으면 점을 붙이지 않는다.
    let renameReasons: [String]

    // Table 정렬용(옵셔널을 못 쓰므로)
    var modDateSort: Date { modDate ?? .distantPast }
    var sizeSort: Int64 { size ?? -1 }

    init(url: URL) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .isHiddenKey, .contentModificationDateKey,
            .fileSizeKey, .localizedTypeDescriptionKey, .isSymbolicLinkKey,
        ]
        let v = try? url.resourceValues(forKeys: keys)
        let name = url.lastPathComponent
        let isPackage = v?.isPackage ?? false
        self.url = url
        self.name = name
        let isLink = v?.isSymbolicLink ?? false
        var rawDir = v?.isDirectory ?? false
        if isLink {   // 링크 대상이 폴더인지 확인(/tmp 같은 링크로 들어갈 수 있게)
            let t = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey])
            rawDir = t?.isDirectory ?? false
        }
        self.isSymlink = isLink
        self.isDirectory = rawDir && !isPackage
        self.isHidden = name.hasPrefix(".") || (v?.isHidden ?? false)
        self.modDate = v?.contentModificationDate
        self.size = rawDir ? nil : v?.fileSize.map { Int64($0) }
        self.kind = v?.localizedTypeDescription ?? (isDirectory ? String(localized: "Folder") : String(localized: "Document"))
        self.renameReasons = NameSanitizer.sanitize(name).reasons
    }

    /// 폴더 내용을 읽는다(백그라운드에서 부른다). 읽을 수 없으면 던진다.
    static func readDirectory(_ url: URL) throws -> [FileItem] {
        // URL 판 contentsOfDirectory 는 링크로 가는 폴더를 못 읽으므로 경로 판을 쓴다(항목 URL 은 링크 경로 아래로 유지)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
        return names.map { FileItem(url: url.appendingPathComponent($0)) }
    }
}

/// 16 pt 아이콘 캐시. 폴더·확장자별로 한 번만 가져온다(수천 개 목록에서도 가볍게). 패키지(.app 등)는 파일마다.
@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for item: FileItem) -> NSImage {
        let key: String
        if item.isDirectory { key = "dir" }
        else if ["app", "bundle", "framework", "plugin"].contains(item.url.pathExtension.lowercased()) { key = item.url.path }
        else { key = "ext:" + item.url.pathExtension.lowercased() }
        if let hit = cache[key] { return hit }
        let img = NSWorkspace.shared.icon(forFile: item.url.path)
        img.size = NSSize(width: 16, height: 16)
        cache[key] = img
        return img
    }

    static func icon(forPath path: String) -> NSImage {
        let key = "p:" + path
        if let hit = cache[key] { return hit }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 16, height: 16)
        if cache.count < 2000 { cache[key] = img }
        return img
    }
}

nonisolated enum Format {
    static func size(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
    static func size(_ n: Int64?) -> String {
        guard let n else { return "--" }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }
}
