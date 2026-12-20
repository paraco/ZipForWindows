import Foundation
import Compression

/// Windows 에서 안전하게 풀리는 zip 을 직접 쓰는 순수 로직. UI 와 분리되어 백그라운드에서 돌릴 수 있다.
/// zip64 는 지원하지 않는다(한계를 넘으면 한국어 오류로 멈춘다).
nonisolated struct ZipBuilder: Sendable {
    var limits = ZipLimits()
    /// 경로가 이 글자 수를 넘으면 경고(Windows 260자 제한에 가까움).
    var pathWarningLength = 200
    /// 진행 콜백 최소 간격(초). 시험에서는 0 으로 모든 호출을 받는다.
    var progressInterval: TimeInterval = 0.1

    init(limits: ZipLimits = ZipLimits()) {
        self.limits = limits
    }

    // MARK: - 계획 단계

    private struct PlannedEntry {
        let url: URL
        let zipPath: String      // 폴더는 '/' 로 끝남
        let isDirectory: Bool
        let modDate: Date
        let size: UInt64
    }

    private struct Plan {
        var entries: [PlannedEntry] = []
        var renamed: [ZipRename] = []
        var skipped: [ZipSkip] = []
        var warnings: [String] = []
        var nfcCount = 0
        var usedPaths: Set<String> = []   // 소문자 zip 경로(끝 '/' 없음)
    }

    private static func isExcluded(_ name: String) -> String? {
        if name == ".DS_Store" { return String(localized: "macOS metadata (.DS_Store)") }
        if name.hasPrefix("._") { return String(localized: "macOS metadata (._ file)") }
        if name == "__MACOSX" { return String(localized: "macOS metadata (__MACOSX folder)") }
        return nil
    }

    private func allocate(
        component original: String, zipParent: String, originalParent: String, plan: inout Plan
    ) -> String {
        let sanitized = NameSanitizer.sanitize(original)
        var name = sanitized.name
        var reasons = sanitized.reasons
        if sanitized.nfcApplied { plan.nfcCount += 1 }
        var n = 1
        var candidate = name
        var collided = false
        while plan.usedPaths.contains((zipParent + candidate).lowercased()) {
            n += 1
            candidate = NameSanitizer.withSuffix(name, n)
            collided = true
        }
        if collided {
            reasons.append(String(localized: "Added a number because the same folder has a name that differs only in case (or becomes identical after cleanup)"))
            name = candidate
        }
        plan.usedPaths.insert((zipParent + name).lowercased())
        if !reasons.isEmpty {
            plan.renamed.append(ZipRename(
                original: originalParent + original,
                renamed: zipParent + name,
                reason: reasons.joined(separator: "; ")))
        }
        return name
    }

    private func collect(
        url: URL, zipParent: String, originalParent: String, plan: inout Plan
    ) throws {
        let original = url.lastPathComponent
        let displayPath = originalParent + original
        if Task.isCancelled { throw ZipError.cancelled }

        if let why = Self.isExcluded(original) {
            plan.skipped.append(ZipSkip(path: displayPath, reason: why))
            return
        }

        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let values: URLResourceValues
        do { values = try url.resourceValues(forKeys: keys) } catch {
            throw ZipError.io(displayPath, error.localizedDescription)
        }
        if values.isSymbolicLink == true {
            plan.skipped.append(ZipSkip(path: displayPath, reason: String(localized: "Symbolic link (not followed)")))
            return
        }
        let isDir = values.isDirectory == true
        if !isDir && values.isRegularFile != true {
            plan.skipped.append(ZipSkip(path: displayPath, reason: String(localized: "Not a regular file (socket, device, etc.)")))
            return
        }

        let name = allocate(component: original, zipParent: zipParent, originalParent: originalParent, plan: &plan)
        let zipPath = zipParent + name + (isDir ? "/" : "")
        if zipPath.count > pathWarningLength {
            plan.warnings.append(String(localized: "Path is \(zipPath.count) characters long (Windows allows about 260): \(zipPath)"))
        }
        plan.entries.append(PlannedEntry(
            url: url, zipPath: zipPath, isDirectory: isDir,
            modDate: values.contentModificationDate ?? Date(),
            size: isDir ? 0 : UInt64(max(0, values.fileSize ?? 0))))

        if isDir {
            let childNames: [String]
            do { childNames = try Self.listDirectory(url) } catch {
                throw ZipError.io(displayPath, error.localizedDescription)
            }
            for childName in childNames.sorted() {
                let child = url.appendingPathComponent(childName)
                try collect(url: child, zipParent: zipPath, originalParent: displayPath + "/", plan: &plan)
            }
        }
    }

    /// 폴더 안 이름 목록. FileManager.contentsOfDirectory 는 `._*` 파일을 숨기므로(보고에 남기려면 보여야 한다) readdir 을 쓴다.
    private static func listDirectory(_ url: URL) throws -> [String] {
        guard let dir = opendir(url.path) else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            names.append(name)
        }
        return names
    }

    // MARK: - 출력 이름

    /// 이름 칸에 적은 글자를 zip 이름(확장자 없음)으로 정리한다. `.zip` 은 떼고, 경로 구분자·Windows 금지 문자는 고친다. 비면 `Archive`(한국어 화면에서는 `압축`).
    static func cleanBaseName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.lowercased().hasSuffix(".zip") { name = String(name.dropLast(4)) }
        name = name.replacingOccurrences(of: "/", with: "_")
        if name.isEmpty { return String(localized: "Archive") }
        return NameSanitizer.sanitize(name).name
    }

    /// 만들 zip 의 경로(같은 이름이 있으면 ` 2`, ` 3` …). `build` 와 화면 미리보기가 같은 함수를 쓴다.
    static func outputURL(for inputs: [URL], options: ZipOptions = ZipOptions()) -> URL {
        let first = inputs[0]
        let dir = options.outputDirectory ?? first.deletingLastPathComponent()
        let base = options.baseName.map(cleanBaseName) ?? (inputs.count == 1 ? first.lastPathComponent : String(localized: "Archive"))
        let fm = FileManager.default
        var n = 1
        var url = dir.appendingPathComponent("\(base).zip")
        while fm.fileExists(atPath: url.path) {
            n += 1
            url = dir.appendingPathComponent("\(base) \(n).zip")
        }
        return url
    }

    // MARK: - 실행

    func build(inputs rawInputs: [URL], options: ZipOptions = ZipOptions(), progress: (@Sendable (ZipProgress) -> Void)? = nil) throws -> ZipReport {
        // 같은 경로 중복 제거
        var seen = Set<String>()
        var inputs: [URL] = []
        for u in rawInputs {
            if seen.insert(PathKey.key(u)).inserted { inputs.append(u.standardizedFileURL) }
        }
        guard !inputs.isEmpty else { throw ZipError.noInputs }

        var plan = Plan()
        for url in inputs {
            try collect(url: url, zipParent: "", originalParent: "", plan: &plan)
        }
        let fileCount = plan.entries.filter { !$0.isDirectory }.count
        let folderCount = plan.entries.count - fileCount
        if plan.entries.isEmpty || fileCount == 0 { throw ZipError.noFiles }
        if plan.entries.count > limits.maxEntries { throw ZipError.tooManyEntries(plan.entries.count) }

        let finalURL = Self.outputURL(for: inputs, options: options)
        let outDir = finalURL.deletingLastPathComponent()
        let partURL = outDir.appendingPathComponent(".\(finalURL.lastPathComponent).part")
        let fm = FileManager.default
        var outIsDir: ObjCBool = false
        guard fm.fileExists(atPath: outDir.path, isDirectory: &outIsDir), outIsDir.boolValue else {
            throw ZipError.outputFolder(outDir, .missing)
        }
        guard fm.isWritableFile(atPath: outDir.path) else {
            throw ZipError.outputFolder(outDir, .notWritable)
        }
        try? fm.removeItem(at: partURL)
        guard fm.createFile(atPath: partURL.path, contents: nil) else {
            throw ZipError.outputFolder(outDir, .cannotCreateTemp)
        }

        do {
            let handle = try FileHandle(forWritingTo: partURL)
            var closed = false
            defer { if !closed { try? handle.close() } }

            let result = try write(plan: plan, to: handle, progress: progress)
            try handle.close()
            closed = true

            do { try fm.moveItem(at: partURL, to: finalURL) } catch {
                throw ZipError.io(finalURL.lastPathComponent, error.localizedDescription)
            }
            let zipFileSize = ((try? fm.attributesOfItem(atPath: finalURL.path))?[.size] as? NSNumber)?.uint64Value ?? 0
            return ZipReport(
                zipURL: finalURL, fileCount: fileCount, folderCount: folderCount,
                originalSize: result.original, zipFileSize: zipFileSize, nfcNormalizedCount: plan.nfcCount,
                renamed: plan.renamed, skipped: plan.skipped, warnings: plan.warnings)
        } catch {
            try? fm.removeItem(at: partURL)
            throw error
        }
    }

    // MARK: - zip 쓰기

    private struct Written {
        let nameBytes: [UInt8]
        let flags: UInt16 = 0x0800
        let method: UInt16
        let time: UInt16
        let date: UInt16
        let crc: UInt32
        let csize: UInt32
        let usize: UInt32
        let offset: UInt32
        let external: UInt32
    }

    private func write(
        plan: Plan, to handle: FileHandle, progress: (@Sendable (ZipProgress) -> Void)?
    ) throws -> (original: UInt64, compressed: UInt64) {
        let limit = limits.sizeLimit
        var written: [Written] = []
        written.reserveCapacity(plan.entries.count)
        var offset: UInt64 = 0
        var totalOriginal: UInt64 = 0
        var totalCompressed: UInt64 = 0
        let reporter = ZipProgressReporter(
            callback: progress, interval: progressInterval,
            bytesTotal: plan.entries.reduce(0) { $0 + $1.size }, entryTotal: plan.entries.count)

        for (index, entry) in plan.entries.enumerated() {
            if Task.isCancelled { throw ZipError.cancelled }
            reporter.startEntry(entry.zipPath, done: index)
            guard offset < limit else { throw ZipError.archiveTooLarge }
            let nameBytes = Array(entry.zipPath.utf8)
            let (dosDate, dosTime) = Self.dosDateTime(entry.modDate)
            let localOffset = offset

            var crc: UInt32 = 0
            var csize: UInt64 = 0
            var usize: UInt64 = 0
            var method: UInt16 = 0

            // 크기를 미리 알면 (파일) 먼저 한계 검사
            if !entry.isDirectory {
                let attrs = try? FileManager.default.attributesOfItem(atPath: entry.url.path)
                if let size = (attrs?[.size] as? NSNumber)?.uint64Value, size >= limit {
                    throw ZipError.fileTooLarge(entry.zipPath)
                }
            }

            // 로컬 헤더 (CRC·크기는 나중에 되돌아와 써넣는다)
            let provisionalMethod: UInt16 = entry.isDirectory ? 0 : 8
            var header = Self.localHeader(
                nameBytes: nameBytes, method: provisionalMethod, time: dosTime, date: dosDate)
            try Self.put(handle, header)
            offset += UInt64(header.count)

            if !entry.isDirectory {
                let r = try Self.writeFileData(
                    entry: entry, to: handle, limit: limit, onBytes: { reporter.chunk($0) })
                reporter.finishEntry(r.usize)
                crc = r.crc; csize = r.csize; usize = r.usize
                offset += csize
                if usize == 0 {
                    // 크기 0 → stored. 압축 쪽이 쓴 바이트는 없애야 하므로 되돌려 자른다.
                    try handle.truncate(atOffset: UInt64(localOffset) + UInt64(header.count))
                    try handle.seek(toOffset: UInt64(localOffset) + UInt64(header.count))
                    offset = localOffset + UInt64(header.count)
                    csize = 0
                    method = 0
                } else {
                    method = 8
                }
                guard csize < limit, usize < limit else { throw ZipError.fileTooLarge(entry.zipPath) }
                guard offset < limit else { throw ZipError.archiveTooLarge }
                // 헤더 되써넣기
                header = Self.localHeader(
                    nameBytes: nameBytes, method: method, time: dosTime, date: dosDate,
                    crc: crc, csize: UInt32(csize), usize: UInt32(usize))
                try handle.seek(toOffset: localOffset)
                try Self.put(handle, header)
                try handle.seek(toOffset: offset)
            }

            totalOriginal += usize
            totalCompressed += csize
            written.append(Written(
                nameBytes: nameBytes, method: method, time: dosTime, date: dosDate,
                crc: crc, csize: UInt32(csize), usize: UInt32(usize),
                offset: UInt32(localOffset),
                external: Self.externalAttributes(for: entry)))
        }

        // 중앙 디렉터리
        let cdOffset = offset
        guard cdOffset < limit else { throw ZipError.archiveTooLarge }
        var cd = Data()
        for w in written {
            cd.append(le32: 0x0201_4b50)
            cd.append(le16: 0x031E)           // version made by: Unix 호스트(3), 스펙 3.0
            cd.append(le16: 20)               // version needed
            cd.append(le16: w.flags)
            cd.append(le16: w.method)
            cd.append(le16: w.time)
            cd.append(le16: w.date)
            cd.append(le32: w.crc)
            cd.append(le32: w.csize)
            cd.append(le32: w.usize)
            cd.append(le16: UInt16(w.nameBytes.count))
            cd.append(le16: 0)                // extra
            cd.append(le16: 0)                // comment
            cd.append(le16: 0)                // disk
            cd.append(le16: 0)                // internal attrs
            cd.append(le32: w.external)
            cd.append(le32: w.offset)
            cd.append(contentsOf: w.nameBytes)
        }
        guard UInt64(cd.count) < limit, cdOffset + UInt64(cd.count) + 22 < limit else {
            throw ZipError.archiveTooLarge
        }
        try Self.put(handle, cd)

        var eocd = Data()
        eocd.append(le32: 0x0605_4b50)
        eocd.append(le16: 0)
        eocd.append(le16: 0)
        eocd.append(le16: UInt16(written.count))
        eocd.append(le16: UInt16(written.count))
        eocd.append(le32: UInt32(cd.count))
        eocd.append(le32: UInt32(cdOffset))
        eocd.append(le16: 0)
        try Self.put(handle, eocd)

        reporter.finish()
        return (totalOriginal, totalCompressed)
    }

    private static func put(_ handle: FileHandle, _ data: Data) throws {
        do { try handle.write(contentsOf: data) } catch {
            throw ZipError.io(String(localized: "Writing zip"), error.localizedDescription)
        }
    }

    private static func localHeader(
        nameBytes: [UInt8], method: UInt16, time: UInt16, date: UInt16,
        crc: UInt32 = 0, csize: UInt32 = 0, usize: UInt32 = 0
    ) -> Data {
        var h = Data()
        h.append(le32: 0x0403_4b50)
        h.append(le16: 20)
        h.append(le16: 0x0800)               // 비트 11: UTF-8 이름
        h.append(le16: method)
        h.append(le16: time)
        h.append(le16: date)
        h.append(le32: crc)
        h.append(le32: csize)
        h.append(le32: usize)
        h.append(le16: UInt16(nameBytes.count))
        h.append(le16: 0)
        h.append(contentsOf: nameBytes)
        return h
    }

    /// 파일을 64 KB 씩 읽어 CRC 를 계산하고 raw deflate 로 압축해 쓴다.
    private static func writeFileData(
        entry: PlannedEntry, to out: FileHandle, limit: UInt64, onBytes: (UInt64) -> Void
    ) throws -> (crc: UInt32, csize: UInt64, usize: UInt64) {
        let input: FileHandle
        do { input = try FileHandle(forReadingFrom: entry.url) } catch {
            throw ZipError.io(entry.zipPath, error.localizedDescription)
        }
        defer { try? input.close() }

        var crc = CRC32()
        var usize: UInt64 = 0
        var csize: UInt64 = 0
        var tooLarge = false
        var writeError: Error?

        let filter = try OutputFilter(.compress, using: .zlib, bufferCapacity: 65_536) { (chunk: Data?) in
            guard let chunk, !chunk.isEmpty else { return }
            csize += UInt64(chunk.count)
            do { try out.write(contentsOf: chunk) } catch { writeError = error; throw error }
        }
        do {
            while true {
                if Task.isCancelled { throw ZipError.cancelled }
                let chunk: Data?
                do { chunk = try input.read(upToCount: 65_536) } catch {
                    throw ZipError.io(entry.zipPath, error.localizedDescription)
                }
                guard let chunk, !chunk.isEmpty else { break }
                usize += UInt64(chunk.count)
                if usize >= limit { tooLarge = true; break }
                crc.update(chunk)
                try filter.write(chunk)
                onBytes(usize)
                if csize >= limit { tooLarge = true; break }
            }
            if !tooLarge { try filter.finalize() }
        } catch let e as ZipError {
            throw e
        } catch {
            throw ZipError.io(entry.zipPath, (writeError ?? error).localizedDescription)
        }
        if tooLarge || csize >= limit { throw ZipError.fileTooLarge(entry.zipPath) }
        return (crc.value, csize, usize)
    }

    /// 상위 16비트에 Unix 모드, 하위 비트에 DOS 폴더 표시(0x10).
    private static func externalAttributes(for entry: PlannedEntry) -> UInt32 {
        if entry.isDirectory { return (0o040755 << 16) | 0x10 }
        let perms = (try? FileManager.default.attributesOfItem(atPath: entry.url.path))?[.posixPermissions] as? NSNumber
        let executable = ((perms?.intValue ?? 0) & 0o111) != 0
        return UInt32(executable ? 0o100755 : 0o100644) << 16
    }

    // MARK: - DOS 시각

    /// DOS 날짜·시간. 1980-01-01 00:00:00 보다 이르면 그 값으로, 2107-12-31 23:59:58 보다 늦으면 그 값으로 통째로 누른다.
    /// 시간은 2초 단위(홀수 초는 내림). 순수 함수라 시간대를 넘겨 시험할 수 있다.
    static func dosDateTime(_ date: Date, timeZone: TimeZone = .current) -> (date: UInt16, time: UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = c.year ?? 1980
        if year < 1980 { return (UInt16(1 << 5 | 1), 0) }
        if year > 2107 { return (UInt16(127 << 9 | 12 << 5 | 31), UInt16(23 << 11 | 59 << 5 | 29)) }
        let d = UInt16((year - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        let t = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | ((c.second ?? 0) / 2))
        return (d, t)
    }
}

private extension Data {
    mutating func append(le16 v: UInt16) {
        append(UInt8(v & 0xFF)); append(UInt8(v >> 8))
    }
    mutating func append(le32 v: UInt32) {
        append(UInt8(v & 0xFF)); append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF)); append(UInt8(v >> 24))
    }
}
