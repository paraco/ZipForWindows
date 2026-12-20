import Foundation

/// zip 크기 한계. 기본값은 zip64 없이 쓸 수 있는 최댓값이다(시험에서는 작게 줄여 쓴다).
nonisolated struct ZipLimits: Sendable {
    var maxEntries: Int = 65_535
    /// 파일 크기·압축 크기·오프셋·전체 크기가 이 값 이상이면 오류.
    var sizeLimit: UInt64 = 0xFFFF_FFFF
}

nonisolated struct ZipRename: Sendable, Equatable {
    let original: String
    let renamed: String
    let reason: String
}

nonisolated struct ZipSkip: Sendable, Equatable {
    let path: String
    let reason: String
}

nonisolated struct ZipReport: Sendable {
    let zipURL: URL
    let fileCount: Int
    let folderCount: Int
    let originalSize: UInt64
    /// 만들어진 zip 파일의 실제 크기(헤더·중앙 디렉터리 포함).
    let zipFileSize: UInt64
    /// NFC 정규화만 일어난 이름 부분의 수(바뀐 이름 목록에는 넣지 않는다).
    let nfcNormalizedCount: Int
    let renamed: [ZipRename]
    let skipped: [ZipSkip]
    let warnings: [String]
}

/// 출력 위치·이름 지정. 비워 두면 기존 자동 규칙(첫 항목의 상위 폴더, 항목 하나면 그 이름·여럿이면 `Archive`, 한국어 화면에서는 `압축`).
nonisolated struct ZipOptions: Sendable, Equatable {
    var outputDirectory: URL?
    /// `.zip` 을 뺀 이름(붙어 있어도 떼고, 이름 자체도 정리한다).
    var baseName: String?

    init(outputDirectory: URL? = nil, baseName: String? = nil) {
        self.outputDirectory = outputDirectory
        self.baseName = baseName
    }
}

nonisolated struct ZipProgress: Sendable {
    var current: String
    /// 끝낸 항목 수 / 전체 항목 수
    var done: Int
    var total: Int
    /// 읽은 원본 바이트 / 전체 원본 바이트(압축 전에 미리 합산). 0 에서 bytesTotal 까지 줄지 않는다.
    var bytesDone: UInt64 = 0
    var bytesTotal: UInt64 = 0

    /// 0...1. 바이트 합이 0(빈 파일뿐)이면 항목 수로 계산한다.
    var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        return total > 0 ? min(1, Double(done) / Double(total)) : 0
    }
}

/// 저장 폴더가 문제인 이유. 다른 폴더를 고르면 해결되는 것들이다.
nonisolated enum OutputFolderProblem: Sendable, Equatable {
    case missing
    case notWritable
    case cannotCreateTemp
}

nonisolated enum ZipError: LocalizedError, Sendable {
    case noInputs
    case noFiles
    case tooManyEntries(Int)
    case fileTooLarge(String)
    case archiveTooLarge
    case io(String, String)
    /// 저장 폴더 문제(폴더 전체 경로를 담아, 화면이 "저장 위치 바꾸기" 를 내놓을 수 있게 한다).
    case outputFolder(URL, OutputFolderProblem)
    case cancelled

    /// 저장 폴더 문제면 그 폴더. 아니면 nil.
    var outputFolderURL: URL? {
        if case .outputFolder(let url, _) = self { return url }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .noInputs:
            return String(localized: "There are no files or folders to compress.")
        case .noFiles:
            return String(localized: "There are no files to add to the archive. (macOS metadata such as .DS_Store and ._*, and symbolic links, are excluded.)")
        case .tooManyEntries(let n):
            return String(localized: "Too many items (\(n)). zip64 is not supported, so one zip can hold at most 65,535 entries. Please compress in smaller parts.")
        case .fileTooLarge(let p):
            return String(localized: "'\(p)' reaches the 4 GB limit. zip64 is not supported, so it can’t be created.")
        case .archiveTooLarge:
            return String(localized: "The whole zip reaches the 4 GB limit. zip64 is not supported, so it can’t be created. Please compress in smaller parts.")
        case .cancelled:
            return String(localized: "Canceled.")
        case .io(let p, let msg):
            return String(localized: "Error while processing '\(p)': \(msg)")
        case .outputFolder(let url, let problem):
            let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            switch problem {
            case .missing:
                return String(localized: "The save folder '\(name)' could not be found.")
            case .notWritable:
                return String(localized: "You don’t have permission to write to the save folder '\(name)'. Choose a different save location.")
            case .cannotCreateTemp:
                return String(localized: "Can’t create a temporary file in the save folder '\(name)'. Choose a different save location.")
            }
        }
    }
}

/// 경로 비교 열쇠. 부모 폴더의 심볼릭 링크를 풀고(/tmp ↔ /private/tmp), 대소문자를 무시하고, 유니코드를 NFC 로 맞춘다.
/// 마지막 이름은 풀지 않는다(링크 자체는 링크로 남겨 건너뛰는 규칙을 지킨다).
nonisolated enum PathKey {
    /// `caseSensitive` 는 그 경로가 놓인 볼륨이 대소문자를 구분하는지 알려 주는 함수(시험에서 바꿔 끼운다).
    /// 구분하는 볼륨이면 대소문자를 보존해, 이름만 대소문자가 다른 서로 다른 항목이 하나로 합쳐지지 않게 한다.
    static func key(_ url: URL, caseSensitive: ((URL) -> Bool)? = nil) -> String {
        let std = url.standardizedFileURL
        let parent = std.deletingLastPathComponent().resolvingSymlinksInPath()
        let full = parent.appendingPathComponent(std.lastPathComponent).path.precomposedStringWithCanonicalMapping
        return (caseSensitive ?? volumeIsCaseSensitive)(parent) ? full : full.lowercased()
    }

    /// 볼륨이 대소문자를 구분하는지(`volumeSupportsCaseSensitiveNamesKey`). 알 수 없으면 구분하지 않는 것으로 본다(macOS 기본).
    static func volumeIsCaseSensitive(_ folder: URL) -> Bool {
        var url = folder
        let fm = FileManager.default
        while !fm.fileExists(atPath: url.path), url.path != "/" { url = url.deletingLastPathComponent() }
        return (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames ?? false
    }

    /// 상위/하위 판정용: 열쇠 끝에 `/` 를 붙인 것.
    static func prefix(_ key: String) -> String { key.hasSuffix("/") ? key : key + "/" }
}
