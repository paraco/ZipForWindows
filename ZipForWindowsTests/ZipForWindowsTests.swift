import XCTest
import AppKit
@testable import ZipForWindows

// MARK: - 도우미

struct ParsedEntry {
    let name: String
    let nameBytes: [UInt8]
    let localFlags: UInt16
    let centralFlags: UInt16
    let method: UInt16
    let csize: UInt32
    let usize: UInt32
    let versionMadeBy: UInt16
    let versionNeeded: UInt16
    let external: UInt32
}

/// zip 을 직접 파싱한다(EOCD → 중앙 디렉터리 → 각 로컬 헤더).
func parseZip(_ url: URL) throws -> [ParsedEntry] {
    let d = [UInt8](try Data(contentsOf: url))
    func u16(_ o: Int) -> UInt16 { UInt16(d[o]) | UInt16(d[o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }
    guard d.count >= 22, u32(d.count - 22) == 0x0605_4b50 else { throw NSError(domain: "zip", code: 1) }
    let eocd = d.count - 22
    let count = Int(u16(eocd + 10))
    var p = Int(u32(eocd + 16))
    var out: [ParsedEntry] = []
    for _ in 0..<count {
        guard u32(p) == 0x0201_4b50 else { throw NSError(domain: "zip", code: 2) }
        let cflags = u16(p + 8), method = u16(p + 10)
        let csize = u32(p + 20), usize = u32(p + 24)
        let vmade = u16(p + 4), vneed = u16(p + 6), ext = u32(p + 38)
        let nlen = Int(u16(p + 28)), elen = Int(u16(p + 30)), clen = Int(u16(p + 32))
        let lo = Int(u32(p + 42))
        let nameBytes = Array(d[(p + 46)..<(p + 46 + nlen)])
        guard u32(lo) == 0x0403_4b50 else { throw NSError(domain: "zip", code: 3) }
        let lflags = u16(lo + 6)
        XCTAssertEqual(u16(lo + 8), method, "로컬·중앙 압축 방식이 다름")
        XCTAssertEqual(u32(lo + 18), csize, "로컬·중앙 압축 크기가 다름")
        XCTAssertEqual(u32(lo + 22), usize, "로컬·중앙 원본 크기가 다름")
        out.append(ParsedEntry(
            name: String(decoding: nameBytes, as: UTF8.self), nameBytes: nameBytes,
            localFlags: lflags, centralFlags: cflags, method: method, csize: csize, usize: usize,
            versionMadeBy: vmade, versionNeeded: vneed, external: ext))
        p += 46 + nlen + elen + clen
    }
    return out
}

@discardableResult
func runTool(_ path: String, _ args: [String]) throws -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    var env = ProcessInfo.processInfo.environment
    env["LC_ALL"] = "en_US.UTF-8"   // unzip 이 UTF-8 이름을 다루도록
    p.environment = env
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

class ZipTestCase: XCTestCase {
    var root: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("zfw-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    @discardableResult
    func makeFile(_ rel: String, _ data: Data, in dir: URL? = nil) throws -> URL {
        let url = (dir ?? root).appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult
    func makeFile(_ rel: String, text: String, in dir: URL? = nil) throws -> URL {
        try makeFile(rel, Data(text.utf8), in: dir)
    }

    func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// Swift 의 == 는 정규화가 달라도 같다고 하므로 UTF-8 바이트로 비교한다.
    func assertNFC(_ e: ParsedEntry, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(e.nameBytes, Array(nfc(e.name).utf8), "NFC 가 아님: \(e.name)", file: file, line: line)
    }

    func assertValid(_ zip: URL, file: StaticString = #filePath, line: UInt = #line) throws -> [ParsedEntry] {
        let t = try runTool("/usr/bin/unzip", ["-t", zip.path])
        XCTAssertEqual(t.status, 0, "unzip -t 실패: \(t.output)", file: file, line: line)
        let entries = try parseZip(zip)
        let forbidden = Set<Character>(["<", ">", ":", "\"", "|", "?", "*", "\\"])
        for e in entries {
            XCTAssertEqual(e.localFlags & 0x0800, 0x0800, "로컬 헤더 비트 11 없음: \(e.name)", file: file, line: line)
            XCTAssertEqual(e.centralFlags & 0x0800, 0x0800, "중앙 디렉터리 비트 11 없음: \(e.name)", file: file, line: line)
            assertNFC(e, file: file, line: line)
            XCTAssertEqual(e.versionMadeBy, 0x031E, "version made by 가 Unix 3.0 이 아님: \(e.name)", file: file, line: line)
            XCTAssertEqual(e.versionNeeded, 20, file: file, line: line)
            if e.name.hasSuffix("/") {
                XCTAssertEqual(e.external, (0o040755 << 16) | 0x10, "폴더 external attrs: \(e.name)", file: file, line: line)
            } else {
                XCTAssertEqual(e.external >> 16 & 0o170000, 0o100000, "파일 모드: \(e.name)", file: file, line: line)
                XCTAssertEqual(e.external & 0xFFFF, 0, file: file, line: line)
            }
            XCTAssertFalse(e.name.contains(where: { forbidden.contains($0) }), "금지 문자: \(e.name)", file: file, line: line)
            XCTAssertFalse(e.name.unicodeScalars.contains(where: { $0.value < 0x20 }), "제어문자: \(e.name)", file: file, line: line)
            for part in e.name.split(separator: "/") {
                XCTAssertFalse(part.hasSuffix(".") || part.hasSuffix(" "), "끝 공백·마침표: \(e.name)", file: file, line: line)
            }
        }
        return entries
    }

    func extract(_ zip: URL) throws -> URL {
        let dest = root.appendingPathComponent("extracted-\(UUID().uuidString)")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let r = try runTool("/usr/bin/unzip", ["-q", "-d", dest.path, zip.path])
        XCTAssertEqual(r.status, 0, "풀기 실패: \(r.output)")
        return dest
    }

    func names(_ entries: [ParsedEntry]) -> [String] { entries.map(\.name) }
}

// MARK: - 이름 정리 단위 시험

final class NameSanitizerTests: XCTestCase {
    func testNFD() {
        let nfd = "한글.txt".decomposedStringWithCanonicalMapping
        XCTAssertFalse(NameSanitizer.sameScalars(nfd, "한글.txt"))
        let r = NameSanitizer.sanitize(nfd)
        XCTAssertTrue(NameSanitizer.sameScalars(r.name, "한글.txt"))
        XCTAssertTrue(r.nfcApplied)
        XCTAssertTrue(r.reasons.isEmpty, "NFC 만 바뀐 것은 이유 목록에 넣지 않음: \(r.reasons)")
        // 이미 NFC 인 이름은 바뀐 것이 없음
        let again = NameSanitizer.sanitize("한글.txt".precomposedStringWithCanonicalMapping)
        XCTAssertFalse(again.nfcApplied)
        XCTAssertTrue(again.reasons.isEmpty)
        // 다른 규칙과 함께 바뀌면 그 이유만 남는다
        let mixed = NameSanitizer.sanitize("한글:a.txt".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(mixed.name, "한글_a.txt")
        XCTAssertEqual(mixed.reasons.count, 1)
        XCTAssertFalse(mixed.reasons[0].contains("NFC"))
    }

    func testDosDateTime() {
        let utc = TimeZone(identifier: "UTC")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = utc
        func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
        }
        // 1980 이전 → 1980-01-01 00:00:00
        let early = ZipBuilder.dosDateTime(date(1970, 6, 23), timeZone: utc)
        XCTAssertEqual(early.date, 0x0021)
        XCTAssertEqual(early.time, 0)
        // 2026-03-04 05:06:08 → 비트 값 일치
        let a = ZipBuilder.dosDateTime(date(2026, 3, 4, 5, 6, 8), timeZone: utc)
        XCTAssertEqual(a.date, UInt16((2026 - 1980) << 9 | 3 << 5 | 4))
        XCTAssertEqual(a.time, UInt16(5 << 11 | 6 << 5 | 4))
        // 홀수 초는 2초 단위로 내림 (07 → 06)
        let b = ZipBuilder.dosDateTime(date(2026, 3, 4, 5, 6, 7), timeZone: utc)
        XCTAssertEqual(b.time, UInt16(5 << 11 | 6 << 5 | 3))
        // 2107 이후 → 2107-12-31 23:59:58
        let late = ZipBuilder.dosDateTime(date(2150, 1, 1), timeZone: utc)
        XCTAssertEqual(late.date, UInt16(127 << 9 | 12 << 5 | 31))
        XCTAssertEqual(late.time, UInt16(23 << 11 | 59 << 5 | 29))
        // 시간대가 반영됨 (UTC 15:00 = 서울 다음 날 00:00)
        let seoul = TimeZone(identifier: "Asia/Seoul")!
        let c = ZipBuilder.dosDateTime(date(2026, 3, 4, 15, 0, 0), timeZone: seoul)
        XCTAssertEqual(c.date, UInt16((2026 - 1980) << 9 | 3 << 5 | 5))
        XCTAssertEqual(c.time, 0)
    }

    func testForbiddenAndTrailing() {
        XCTAssertEqual(NameSanitizer.sanitize("a:b?c*d.txt").name, "a_b_c_d.txt")
        XCTAssertEqual(NameSanitizer.sanitize("q\"<>|\\x").name, "q_____x")
        XCTAssertEqual(NameSanitizer.sanitize("end.").name, "end_")
        XCTAssertEqual(NameSanitizer.sanitize("end. .").name, "end___")
        XCTAssertEqual(NameSanitizer.sanitize("tab\tx").name, "tab_x")
        XCTAssertEqual(NameSanitizer.sanitize(".gitignore").name, ".gitignore")
        XCTAssertTrue(NameSanitizer.sanitize("normal.txt").reasons.isEmpty)
    }

    func testReserved() {
        XCTAssertEqual(NameSanitizer.sanitize("CON.txt").name, "_CON.txt")
        XCTAssertEqual(NameSanitizer.sanitize("con").name, "_con")
        XCTAssertEqual(NameSanitizer.sanitize("Com1.log").name, "_Com1.log")
        XCTAssertEqual(NameSanitizer.sanitize("LPT9").name, "_LPT9")
        XCTAssertEqual(NameSanitizer.sanitize("COM0").name, "COM0")
        XCTAssertEqual(NameSanitizer.sanitize("CONSOLE.txt").name, "CONSOLE.txt")
    }

    func testSuffix() {
        XCTAssertEqual(NameSanitizer.withSuffix("a.txt", 2), "a (2).txt")
        XCTAssertEqual(NameSanitizer.withSuffix("a", 3), "a (3)")
        XCTAssertEqual(NameSanitizer.withSuffix(".gitignore", 2), ".gitignore (2)")
    }

    func testCRC32() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data()), 0)
    }
}

// MARK: - ZipBuilder 시험

final class ZipBuilderTests: ZipTestCase {

    func testNFDKoreanName() throws {
        let nfd = "한글.txt".decomposedStringWithCanonicalMapping
        let content = Data("안녕".utf8)
        let f = try makeFile(nfd, content)
        let report = try ZipBuilder().build(inputs: [f])
        let entries = try assertValid(report.zipURL)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].nameBytes, Array("한글.txt".precomposedStringWithCanonicalMapping.utf8))
        XCTAssertTrue(report.renamed.isEmpty, "NFC 만 바뀐 것은 '바뀐 이름' 에 없어야 함: \(report.renamed)")
        XCTAssertEqual(report.nfcNormalizedCount, 1)
        // 파일 시스템이 이름을 NFD 로 저장해도 시험은 성립: 풀어서 내용 비교
        let out = try extract(report.zipURL)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("한글.txt")), content)
    }

    func testNFCOnlyIsNotListedAsRenamed() throws {
        // NFC 이름이든 NFD 이름이든 그것만 다르면 renamed 에 들어가지 않는다
        let d = root.appendingPathComponent("보고서".decomposedStringWithCanonicalMapping)
        try makeFile("개요.txt".precomposedStringWithCanonicalMapping, text: "1", in: d)
        try makeFile("본문.txt".decomposedStringWithCanonicalMapping, text: "2", in: d)
        try makeFile("plain.txt", text: "3", in: d)
        for top in [root.appendingPathComponent("보고서".precomposedStringWithCanonicalMapping), d] {
            let r = try ZipBuilder().build(inputs: [top])
            XCTAssertTrue(r.renamed.isEmpty, "\(r.renamed)")
            _ = try assertValid(r.zipURL)
        }
    }

    func testCancelledLeavesNothing() async throws {
        let top = root.appendingPathComponent("c")
        for i in 0..<20 { try makeFile("f\(i).txt", text: String(repeating: "x", count: 1000), in: top) }
        let gate = DispatchSemaphore(value: 0)
        let t = Task.detached { () -> Result<ZipReport, Error> in
            blockUntil(gate)
            return Result { try ZipBuilder().build(inputs: [top]) }
        }
        t.cancel()
        gate.signal()
        let result = await t.value
        guard case .failure(let e) = result, case ZipError.cancelled = e else { return XCTFail("취소 오류가 아님: \(result)") }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["c"], "zip·.part 가 남음")
    }

    func testWindowsUnsafeNames() throws {
        let dir = root.appendingPathComponent("in")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = try makeFile("a:b?c.txt", text: "A", in: dir)
        let b = try makeFile("trail.", text: "B", in: dir)
        let c = try makeFile("CON.txt", text: "C", in: dir)
        let report = try ZipBuilder().build(inputs: [a, b, c])
        let entries = try assertValid(report.zipURL)
        XCTAssertEqual(Set(names(entries)), ["a_b_c.txt", "trail_", "_CON.txt"])
        XCTAssertEqual(Set(report.renamed.map(\.original)), ["a:b?c.txt", "trail.", "CON.txt"])
        let out = try extract(report.zipURL)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("a_b_c.txt"), encoding: .utf8), "A")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("_CON.txt"), encoding: .utf8), "C")
        // 원본은 그대로
        XCTAssertTrue(fm.fileExists(atPath: a.path))
        XCTAssertTrue(fm.fileExists(atPath: c.path))
    }

    func testCaseCollisionAcrossInputs() throws {
        // 서로 다른 폴더의 Same.txt / same.txt 가 zip 루트로 모이는 경우
        let d1 = root.appendingPathComponent("d1"), d2 = root.appendingPathComponent("d2")
        let f1 = try makeFile("Same.txt", text: "one", in: d1)
        let f2 = try makeFile("same.txt", text: "two", in: d2)
        let f3 = try makeFile("SAME.TXT", text: "three", in: root.appendingPathComponent("d3"))
        let report = try ZipBuilder().build(inputs: [f1, f2, f3])
        let entries = try assertValid(report.zipURL)
        XCTAssertEqual(names(entries), ["Same.txt", "same (2).txt", "SAME (3).TXT"])
        XCTAssertEqual(Set(entries.map { $0.name.lowercased() }).count, 3)
        XCTAssertEqual(report.renamed.count, 2)
        let out = try extract(report.zipURL)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("same (2).txt"), encoding: .utf8), "two")
    }

    func testNormalizationCollision() throws {
        // NFC/NFD 로만 다른 이름은 정리하면 같아지므로 번호가 붙어야 한다
        let d1 = root.appendingPathComponent("d1"), d2 = root.appendingPathComponent("d2")
        let f1 = try makeFile("한글.txt".decomposedStringWithCanonicalMapping, text: "1", in: d1)
        let f2 = try makeFile("한글.txt".precomposedStringWithCanonicalMapping, text: "2", in: d2)
        let report = try ZipBuilder().build(inputs: [f1, f2])
        let entries = try assertValid(report.zipURL)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Set(entries.map(\.nameBytes)).count, 2)
    }

    func testExclusionsAndContents() throws {
        let top = root.appendingPathComponent("proj")
        try makeFile(".DS_Store", text: "x", in: top)
        try makeFile("x", text: "x", in: top)
        // Foundation 으로 쓰면 ._ 파일이 사라지는 환경이 있어 touch 로 만든다
        try runTool("/usr/bin/touch", [top.appendingPathComponent("._x").path])
        XCTAssertTrue(fm.fileExists(atPath: top.appendingPathComponent("._x").path), "시험 준비: ._x 가 만들어지지 않음")
        try makeFile("__MACOSX/a.txt", text: "x", in: top)
        try makeFile("sub/.DS_Store", text: "x", in: top)
        try makeFile(".gitignore", text: "build/", in: top)
        try makeFile("empty.bin", Data(), in: top)
        try fm.createDirectory(at: top.appendingPathComponent("emptydir"), withIntermediateDirectories: true)
        let text = String(repeating: "압축이 잘 되는 텍스트 line of text.\n", count: 5000)
        try makeFile("sub/text.txt", text: text, in: top)
        var random = Data(count: 1_048_576)
        random.withUnsafeMutableBytes { buf in
            for i in 0..<buf.count { buf[i] = UInt8.random(in: 0...255) }
        }
        try makeFile("sub/random.bin", random, in: top)
        try fm.createSymbolicLink(at: top.appendingPathComponent("link"), withDestinationURL: top.appendingPathComponent(".gitignore"))

        let progressCalls = Box()
        let report = try ZipBuilder().build(inputs: [top]) { _ in progressCalls.n += 1 }
        XCTAssertGreaterThan(progressCalls.n, 0)
        let entries = try assertValid(report.zipURL)
        let ns = Set(names(entries))
        XCTAssertEqual(ns, ["proj/", ".gitignore".withPrefix("proj/"), "proj/empty.bin", "proj/emptydir/", "proj/x",
                            "proj/sub/", "proj/sub/text.txt", "proj/sub/random.bin"])
        for n in ns {
            XCTAssertFalse(n.contains(".DS_Store") || n.contains("._x") || n.contains("__MACOSX") || n.hasSuffix("/link"))
        }
        // 보고
        XCTAssertEqual(report.fileCount, 5)
        XCTAssertEqual(report.folderCount, 3)
        let skipped = report.skipped.map(\.path)
        XCTAssertTrue(skipped.contains("proj/link"))
        XCTAssertTrue(skipped.contains("proj/.DS_Store"))
        XCTAssertTrue(skipped.contains("proj/._x"), "\(skipped) / \((try? fm.contentsOfDirectory(atPath: top.path)) ?? [])")
        XCTAssertTrue(skipped.contains("proj/__MACOSX"))
        XCTAssertTrue(skipped.contains("proj/sub/.DS_Store"))
        XCTAssertTrue(report.renamed.isEmpty, "바뀐 이름이 없어야 함: \(report.renamed)")
        // 방식
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
        XCTAssertEqual(byName["proj/empty.bin"]?.method, 0)
        XCTAssertEqual(byName["proj/emptydir/"]?.method, 0)
        XCTAssertEqual(byName["proj/sub/text.txt"]?.method, 8)
        XCTAssertLessThan(Int(byName["proj/sub/text.txt"]!.csize), Int(byName["proj/sub/text.txt"]!.usize) / 4)
        XCTAssertEqual(byName["proj/sub/random.bin"]?.usize, 1_048_576)
        XCTAssertEqual(report.originalSize, UInt64(text.utf8.count + 1_048_576 + 6 + 1))
        let actualSize = (try fm.attributesOfItem(atPath: report.zipURL.path)[.size] as! NSNumber).uint64Value
        XCTAssertEqual(report.zipFileSize, actualSize, "요약의 zip 크기가 실제 파일 크기와 달라야 하지 않음")
        XCTAssertGreaterThan(report.zipFileSize, 1_048_576 / 2)
        // 풀어서 바이트 비교
        let out = try extract(report.zipURL)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("proj/sub/random.bin")), random)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("proj/sub/text.txt"), encoding: .utf8), text)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("proj/empty.bin")), Data())
        var isDir: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: out.appendingPathComponent("proj/emptydir").path, isDirectory: &isDir) && isDir.boolValue)
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("proj/.DS_Store").path))
        // 원본 폴더는 그대로 (출력은 상위 폴더)
        XCTAssertEqual(report.zipURL.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path)
        XCTAssertEqual(report.zipURL.lastPathComponent, "proj.zip")
    }

    func testOnlyMetadataFolderIsError() throws {
        let top = root.appendingPathComponent("onlymeta")
        try makeFile(".DS_Store", text: "x", in: top)
        XCTAssertThrowsError(try ZipBuilder().build(inputs: [top])) { e in
            XCTAssertTrue(e is ZipError)
            XCTAssertFalse(e.localizedDescription.isEmpty)
        }
        let left = try fm.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(left, ["onlymeta"], "zip·임시 파일이 남음: \(left)")
        // .DS_Store 파일 하나만 넣어도 마찬가지
        XCTAssertThrowsError(try ZipBuilder().build(inputs: [top.appendingPathComponent(".DS_Store")]))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["onlymeta"])
    }

    func testExistingNameGetsNumber() throws {
        let top = root.appendingPathComponent("x")
        try makeFile("a.txt", text: "a", in: top)
        let r1 = try ZipBuilder().build(inputs: [top])
        XCTAssertEqual(r1.zipURL.lastPathComponent, "x.zip")
        let r2 = try ZipBuilder().build(inputs: [top])
        XCTAssertEqual(r2.zipURL.lastPathComponent, "x 2.zip")
        let r3 = try ZipBuilder().build(inputs: [top])
        XCTAssertEqual(r3.zipURL.lastPathComponent, "x 3.zip")
        XCTAssertTrue(fm.fileExists(atPath: r1.zipURL.path))
        let leftovers = try fm.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".part") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testMultipleInputsNamedArchive() throws {
        let a = try makeFile("a.txt", text: "a")
        let b = try makeFile("b.txt", text: "b")
        let r = try ZipBuilder().build(inputs: [a, b])
        XCTAssertEqual(r.zipURL.lastPathComponent, "Archive.zip")
        let entries = try assertValid(r.zipURL)
        XCTAssertEqual(names(entries), ["a.txt", "b.txt"])
    }

    func testExecutableBitInExternalAttributes() throws {
        let top = root.appendingPathComponent("bin")
        let sh = try makeFile("run.sh", text: "#!/bin/sh\n", in: top)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sh.path)
        try makeFile("plain.txt", text: "x", in: top)
        let r = try ZipBuilder().build(inputs: [top])
        let entries = try assertValid(r.zipURL)
        let by = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
        XCTAssertEqual(by["bin/run.sh"]?.external, UInt32(0o100755) << 16)
        XCTAssertEqual(by["bin/plain.txt"]?.external, UInt32(0o100644) << 16)
    }

    func testSingleFileName() throws {
        let a = try makeFile("report.txt", text: "hello")
        let r = try ZipBuilder().build(inputs: [a])
        XCTAssertEqual(r.zipURL.lastPathComponent, "report.txt.zip")
    }

    func testTooManyEntriesFails() throws {
        let top = root.appendingPathComponent("many")
        for i in 0..<5 { try makeFile("f\(i).txt", text: "x", in: top) }
        let b = ZipBuilder(limits: ZipLimits(maxEntries: 3))
        XCTAssertThrowsError(try b.build(inputs: [top])) { e in
            guard case ZipError.tooManyEntries = e else { return XCTFail("\(e)") }
            XCTAssertTrue(e.localizedDescription.contains("65,535"))
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["many"])
    }

    func testSizeLimitFailsAndCleansUp() throws {
        let top = root.appendingPathComponent("big")
        try makeFile("a.bin", Data(repeating: 7, count: 5000), in: top)
        let b = ZipBuilder(limits: ZipLimits(maxEntries: 65_535, sizeLimit: 1000))
        XCTAssertThrowsError(try b.build(inputs: [top])) { e in
            guard case ZipError.fileTooLarge = e else { return XCTFail("\(e)") }
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["big"], "임시 파일이 남음")
        // 파일은 작지만 전체(오프셋)가 한계를 넘는 경우
        let top2 = root.appendingPathComponent("big2")
        var rnd = Data(count: 400)
        rnd.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8.random(in: 0...255) } }
        for i in 0..<5 { try makeFile("r\(i).bin", rnd, in: top2) }
        let b2 = ZipBuilder(limits: ZipLimits(maxEntries: 65_535, sizeLimit: 1500))
        XCTAssertThrowsError(try b2.build(inputs: [top2])) { e in
            guard case ZipError.archiveTooLarge = e else { return XCTFail("\(e)") }
        }
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: root.path)), ["big", "big2"])
    }

    func testLongPathWarning() throws {
        let part = String(repeating: "a", count: 40)
        try makeFile("\(part)/\(part)/\(part)/\(part)/\(part).txt", text: "x")
        let r = try ZipBuilder().build(inputs: [root.appendingPathComponent(part)])
        XCTAssertEqual(r.warnings.count, 1, "\(r.warnings)")
        XCTAssertTrue(r.warnings[0].contains("characters long"))
        _ = try assertValid(r.zipURL)
    }

    /// 표본 zip 을 임시 폴더에 만든다. 환경변수 ZFW_SAMPLE_DIR(xcodebuild 에서는 TEST_RUNNER_ZFW_SAMPLE_DIR)가 있으면 그 폴더로 복사한다(파이썬 확인용).
    func testWriteSampleForPython() throws {
        let sampleDir = root.appendingPathComponent("sample")
        try fm.createDirectory(at: sampleDir, withIntermediateDirectories: true)
        let top = sampleDir.appendingPathComponent("샘플")
        try makeFile("한글 문서.txt".decomposedStringWithCanonicalMapping, text: "내용", in: top)
        try makeFile("a:b?.txt", text: "x", in: top)
        try makeFile("CON.txt", text: "x", in: top)
        try makeFile("끝점.", text: "x", in: top)
        try makeFile("하위/파일.txt", text: String(repeating: "abc", count: 1000), in: top)
        try fm.createDirectory(at: top.appendingPathComponent("빈폴더"), withIntermediateDirectories: true)
        let r = try ZipBuilder().build(inputs: [top])
        XCTAssertEqual(r.zipURL.deletingLastPathComponent().standardizedFileURL.path, sampleDir.standardizedFileURL.path)
        _ = try assertValid(r.zipURL)
        if let out = ProcessInfo.processInfo.environment["ZFW_SAMPLE_DIR"] {
            try fm.createDirectory(atPath: out, withIntermediateDirectories: true)
            let dest = URL(fileURLWithPath: out).appendingPathComponent(r.zipURL.lastPathComponent)
            try? fm.removeItem(at: dest)
            try fm.copyItem(at: r.zipURL, to: dest)
        }
    }
}

/// 비동기 문맥에서 직접 wait 하면 경고가 나므로 동기 함수로 감싼다.
func blockUntil(_ g: DispatchSemaphore) { g.wait() }

final class Box: @unchecked Sendable { var n = 0 }

private extension String {
    func withPrefix(_ p: String) -> String { p + self }
}
