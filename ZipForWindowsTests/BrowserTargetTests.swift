import XCTest
@testable import ZipForWindows

// MARK: - BrowserModel

@MainActor
final class BrowserModelTests: XCTestCase {
    var root: URL!
    var defaults: UserDefaults!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("zfw-br-\(UUID().uuidString)").standardizedFileURL
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "zfw-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        for d in ["sub", "Alpha"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        for f in ["b.txt", "a.txt", ".hidden", ".DS_Store", "x:y.txt", "한글.txt".decomposedStringWithCanonicalMapping] {
            try Data("x".utf8).write(to: root.appendingPathComponent(f))
        }
        try Data("n".utf8).write(to: root.appendingPathComponent("sub/inner.txt"))
    }

    override func tearDownWithError() throws {
        // 읽기 권한 시험에서 바꾼 권한을 되돌린 뒤 지운다
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("locked").path)
        try? fm.removeItem(at: root)
    }

    func makeModel() async -> BrowserModel {
        let m = BrowserModel(start: root, defaults: defaults)
        await m.waitForLoad()
        return m
    }

    func testNavigationHistoryAndUp() async throws {
        let m = await makeModel()
        XCTAssertEqual(m.currentURL.path, root.path)
        XCTAssertFalse(m.canGoBack)
        let sub = root.appendingPathComponent("sub")
        m.go(to: sub); await m.waitForLoad()
        XCTAssertEqual(m.currentURL.path, sub.path)
        XCTAssertTrue(m.canGoBack)
        XCTAssertEqual(m.visibleItems.map(\.name), ["inner.txt"])
        m.goBack(); await m.waitForLoad()
        XCTAssertEqual(m.currentURL.path, root.path)
        XCTAssertTrue(m.canGoForward)
        m.goForward(); await m.waitForLoad()
        XCTAssertEqual(m.currentURL.path, sub.path)
        m.goUp(); await m.waitForLoad()
        XCTAssertEqual(m.currentURL.path, root.path)
        // 새로 이동하면 앞으로 기록이 지워진다
        m.go(to: sub)
        m.goBack()
        m.go(to: root.appendingPathComponent("Alpha"))
        XCTAssertFalse(m.canGoForward)
        // 마지막 위치가 기억된다
        let again = BrowserModel(defaults: defaults)
        XCTAssertEqual(again.currentURL.path, root.appendingPathComponent("Alpha").path)
    }

    func testHiddenToggleAndDSStore() async throws {
        let m = await makeModel()
        XCTAssertFalse(m.visibleItems.contains { $0.name == ".hidden" })
        XCTAssertFalse(m.visibleItems.contains { $0.name == ".DS_Store" })
        m.showHidden = true
        XCTAssertTrue(m.visibleItems.contains { $0.name == ".hidden" })
        XCTAssertFalse(m.visibleItems.contains { $0.name == ".DS_Store" }, ".DS_Store 는 언제나 감춤")
        m.toggleHidden()
        XCTAssertFalse(m.visibleItems.contains { $0.name == ".hidden" })
    }

    func testSortFoldersFirstAndOrder() async throws {
        let m = await makeModel()
        let names = m.visibleItems.map(\.name)
        XCTAssertEqual(Array(names.prefix(2)), ["Alpha", "sub"], "폴더가 먼저")
        XCTAssertEqual(names.filter { $0 == "a.txt" || $0 == "b.txt" }, ["a.txt", "b.txt"])
        m.sortOrder = [KeyPathComparator(\.name, order: .reverse)]
        let rev = m.visibleItems.map(\.name)
        XCTAssertEqual(Array(rev.prefix(2)), ["sub", "Alpha"])
        XCTAssertEqual(rev.filter { $0 == "a.txt" || $0 == "b.txt" }, ["b.txt", "a.txt"])
    }

    func testSearchFiltersCurrentFolderOnly() async throws {
        let m = await makeModel()
        m.searchText = "txt"
        XCTAssertFalse(m.visibleItems.contains { $0.name == "inner.txt" }, "하위 폴더는 찾지 않음")
        XCTAssertTrue(m.visibleItems.contains { $0.name == "a.txt" })
        XCTAssertTrue(m.visibleItems.contains { $0.name == "b.txt" })
        XCTAssertTrue(m.visibleItems.allSatisfy { $0.name.contains("txt") })
        m.searchText = "nomatch"
        XCTAssertTrue(m.visibleItems.isEmpty)
    }

    func testUnreadableFolderIsError() async throws {
        let locked = root.appendingPathComponent("locked")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let m = await makeModel()
        m.go(to: locked); await m.waitForLoad()
        guard case .failed(let msg) = m.loadState else { return XCTFail("\(m.loadState)") }
        XCTAssertFalse(msg.isEmpty)
        XCTAssertTrue(m.visibleItems.isEmpty)
    }

    func testRenameMarkers() async throws {
        let m = await makeModel()
        let by = Dictionary(uniqueKeysWithValues: m.visibleItems.map { ($0.name, $0) })
        XCTAssertFalse(by["x:y.txt"]!.renameReasons.isEmpty, "금지 문자 이름은 점 표시")
        XCTAssertTrue(by["a.txt"]!.renameReasons.isEmpty)
        let nfdName = "한글.txt".decomposedStringWithCanonicalMapping
        let nfdItem = m.visibleItems.first { NameSanitizer.nfc($0.name) == "한글.txt".precomposedStringWithCanonicalMapping }
        XCTAssertNotNil(nfdItem, nfdName)
        XCTAssertTrue(nfdItem!.renameReasons.isEmpty, "NFC 정규화만 일어나는 이름은 점 표시 안 함")
    }
}

// MARK: - TargetListModel

@MainActor
final class TargetListModelTests: XCTestCase {
    var root: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("zfw-tg-\(UUID().uuidString)").standardizedFileURL
        try fm.createDirectory(at: root.appendingPathComponent("proj/sub"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: root.appendingPathComponent("proj/a.bin"))
        try Data(count: 500).write(to: root.appendingPathComponent("proj/sub/b.bin"))
        try Data("x".utf8).write(to: root.appendingPathComponent("solo.txt"))
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    var proj: URL { root.appendingPathComponent("proj") }

    func testDuplicatesAreIgnored() {
        let m = TargetListModel()
        XCTAssertEqual(m.add([root.appendingPathComponent("solo.txt")]), 1)
        XCTAssertEqual(m.add([root.appendingPathComponent("solo.txt")]), 0)
        XCTAssertEqual(m.items.count, 1)
    }

    func testChildRejectedWhenParentIn() {
        let m = TargetListModel()
        m.add([proj])
        XCTAssertEqual(m.add([proj.appendingPathComponent("a.bin")]), 0)
        XCTAssertEqual(m.items.count, 1)
        XCTAssertEqual(m.notice, "Already included in 'proj'")
    }

    func testParentReplacesChildren() {
        let m = TargetListModel()
        m.add([proj.appendingPathComponent("a.bin"), proj.appendingPathComponent("sub/b.bin")])
        XCTAssertEqual(m.items.count, 2)
        XCTAssertEqual(m.add([proj]), 1)
        XCTAssertEqual(m.items.map(\.name), ["proj"])
        XCTAssertTrue(m.notice?.contains("replaces the items inside it (2)") == true, m.notice ?? "nil")
        // 이름이 접두사만 같은 형제는 하위가 아니다
        let sibling = root.appendingPathComponent("proj2")
        try? fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        XCTAssertEqual(m.add([sibling]), 1)
        XCTAssertEqual(m.items.count, 2)
    }

    func testRemoveAndRemoveAll() {
        let m = TargetListModel()
        m.add([proj, root.appendingPathComponent("solo.txt")])
        m.customName = "내 이름"
        m.remove([proj])
        XCTAssertEqual(m.items.map(\.name), ["solo.txt"])
        XCTAssertEqual(m.customName, "내 이름", "대상이 남아 있으면 이름을 지우지 않음")
        m.removeAll()
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertNil(m.customName, "대상을 다 비우면 직접 적은 이름도 지움")
        XCTAssertTrue(m.selection.isEmpty)
    }

    func testLockedBlocksEditing() {
        var locked = false
        let m = TargetListModel(isLocked: { locked })
        m.add([proj])
        locked = true
        XCTAssertEqual(m.add([root.appendingPathComponent("solo.txt")]), 0)
        XCTAssertTrue(m.notice?.contains("Compression is in progress") == true)
        m.remove([proj])
        XCTAssertEqual(m.items.count, 1)
        locked = false
        m.remove([proj])
        XCTAssertTrue(m.items.isEmpty)
    }

    func testDefaultNameRule() {
        let m = TargetListModel()
        let folder = root.appendingPathComponent("proj/sub")
        m.add([root.appendingPathComponent("solo.txt")])
        XCTAssertEqual(m.defaultName(currentFolder: folder), "solo.txt")
        m.add([proj])
        XCTAssertEqual(m.defaultName(currentFolder: folder), "sub", "여럿이면 지금 왼쪽 폴더 이름")
        XCTAssertEqual(m.effectiveName(currentFolder: folder), "sub")
        m.customName = "내 이름.zip"
        XCTAssertEqual(m.effectiveName(currentFolder: folder), "내 이름.zip")
        XCTAssertEqual(m.options(currentFolder: folder).baseName, "내 이름", ".zip 은 떼고 붙이는 것은 자동")
    }

    func testOutputLocationsAndCollisionPreview() throws {
        let m = TargetListModel()
        m.add([proj])
        let current = root.appendingPathComponent("proj/sub")
        m.saveKind = .source
        XCTAssertNil(m.outputDirectory(currentFolder: current))
        m.refreshPreview(currentFolder: current)
        XCTAssertEqual(m.preview?.url, root.appendingPathComponent("proj.zip"))
        m.saveKind = .current
        XCTAssertEqual(m.outputDirectory(currentFolder: current), current)
        m.saveKind = .desktop
        XCTAssertEqual(m.outputDirectory(currentFolder: current)?.lastPathComponent, "Desktop")
        m.saveKind = .custom
        XCTAssertNil(m.outputDirectory(currentFolder: current), "다른 위치를 아직 안 골랐으면 비어 있음")
        let other = root.appendingPathComponent("out")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        m.customDirectory = other
        XCTAssertEqual(m.outputDirectory(currentFolder: current), other)
        m.refreshPreview(currentFolder: current)
        XCTAssertEqual(m.preview?.url, other.appendingPathComponent("proj.zip"))
        XCTAssertEqual(m.preview?.collided, false)
        // 같은 이름이 있으면 ' 2'
        try Data("z".utf8).write(to: other.appendingPathComponent("proj.zip"))
        m.refreshPreview(currentFolder: current)
        let p = m.preview
        XCTAssertEqual(p?.url.lastPathComponent, "proj 2.zip")
        XCTAssertEqual(p?.collided, true)
    }

    func testTotalSizeEventuallyKnown() async throws {
        let m = TargetListModel()
        m.add([proj])
        XCTAssertEqual(m.totalState, .calculating)
        let end = Date().addingTimeInterval(10)
        while m.totalState == .calculating, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(m.totalState, .known(1500))
    }
}

extension TargetListModelTests {
    func testSymlinkRejectedWithNotice() throws {
        let link = root.appendingPathComponent("lnk")
        try fm.createSymbolicLink(at: link, withDestinationURL: proj)
        let m = TargetListModel()
        XCTAssertEqual(m.add([link]), 0)
        XCTAssertTrue(m.items.isEmpty)
        XCTAssertTrue(m.notice?.contains("Links are not added") == true, m.notice ?? "nil")
    }

    func testNothingAddedExplainsWhy() {
        let m = TargetListModel()
        XCTAssertEqual(m.add([root.appendingPathComponent("없는파일.txt")]), 0)
        XCTAssertTrue(m.notice?.contains("could not be found") == true, m.notice ?? "nil")
        m.add([proj])
        XCTAssertEqual(m.add([proj]), 0)
        XCTAssertTrue(m.notice?.contains("Already in the list") == true, m.notice ?? "nil")
    }

    func testPrivateAliasAndCaseAreSamePath() throws {
        // /var ↔ /private/var 처럼 링크를 거친 같은 경로
        let alt = URL(fileURLWithPath: proj.resolvingSymlinksInPath().path)
        try XCTSkipIf(alt.path == proj.path, "이 환경의 임시 폴더는 링크를 거치지 않음")
        let m = TargetListModel()
        XCTAssertEqual(m.add([proj]), 1)
        XCTAssertEqual(m.add([alt]), 0, "같은 폴더를 다른 경로로 넣어도 중복")
        XCTAssertEqual(m.add([alt.appendingPathComponent("a.bin")]), 0, "하위 항목도 거절")
        XCTAssertTrue(m.notice?.contains("Already included in 'proj'") == true, m.notice ?? "nil")
        XCTAssertEqual(m.items.count, 1)
        // 대소문자 무시(대소문자를 구분하지 않는 볼륨에서만 같은 파일)
        let upper = root.appendingPathComponent("PROJ")
        try XCTSkipUnless(fm.fileExists(atPath: upper.path), "대소문자를 구분하는 볼륨")
        XCTAssertEqual(m.add([upper]), 0)
        XCTAssertEqual(m.items.count, 1)
    }

    func testLockedChooseFilesAndRemoveAll() {
        var locked = false
        let m = TargetListModel(isLocked: { locked })
        m.add([proj, root.appendingPathComponent("solo.txt")])
        locked = true
        m.chooseFiles()      // 잠겨 있으면 패널을 열지 않고 안내만(열면 시험이 멈춘다)
        XCTAssertTrue(m.notice?.contains("Compression is in progress") == true)
        m.removeAll()
        XCTAssertEqual(m.items.count, 2)
    }

    func testDefaultNameForRootFolder() {
        let m = TargetListModel()
        m.add([proj, root.appendingPathComponent("solo.txt")])
        XCTAssertEqual(m.defaultName(currentFolder: URL(fileURLWithPath: "/")), "Archive")
    }

    func testMeasureSkipsMetadataAndReportsFailure() throws {
        let d = root.appendingPathComponent("meas")
        try fm.createDirectory(at: d.appendingPathComponent("__MACOSX"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: d.appendingPathComponent("real.bin"))
        try Data(count: 777).write(to: d.appendingPathComponent(".DS_Store"))
        try Data(count: 555).write(to: d.appendingPathComponent("._real.bin"))
        try Data(count: 333).write(to: d.appendingPathComponent("__MACOSX/x.bin"))
        XCTAssertEqual(TargetListModel.measure(d), 1000)
        XCTAssertNil(TargetListModel.measure(root.appendingPathComponent("없음")), "읽지 못하면 0 이 아니라 nil")
    }
}

extension BrowserModelTests {
    func testSymlinkToFolderIsEnterable() async throws {
        let link = root.appendingPathComponent("lnk")
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("sub"))
        let m = await makeModel()
        let item = try XCTUnwrap(m.visibleItems.first { $0.name == "lnk" })
        XCTAssertTrue(item.isDirectory, "폴더로 가는 링크는 폴더로 본다")
        XCTAssertTrue(item.isSymlink)
        m.enter(item); await m.waitForLoad()
        XCTAssertEqual(m.visibleItems.map(\.name), ["inner.txt"])
    }

    func testGoClearsOldItemsWhileLoading() async throws {
        let m = await makeModel()
        XCTAssertFalse(m.visibleItems.isEmpty)
        m.go(to: root.appendingPathComponent("sub"))
        XCTAssertTrue(m.visibleItems.isEmpty, "옮기는 즉시 옛 목록을 비움")
        XCTAssertEqual(m.loadState, .loading)
        await m.waitForLoad()
        XCTAssertEqual(m.loadState, .loaded)
    }
}

// MARK: - ZipBuilder 확장(출력 지정·섞인 항목·바이트 진행)

final class ZipBuilderOptionsTests: ZipTestCase {
    func testOutputDirectoryAndBaseName() throws {
        let f = try makeFile("in/a.txt", text: "a")
        let out = root.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let r = try ZipBuilder().build(inputs: [f], options: ZipOptions(outputDirectory: out, baseName: "내 압축.zip"))
        XCTAssertEqual(r.zipURL.deletingLastPathComponent().standardizedFileURL, out.standardizedFileURL)
        XCTAssertEqual(r.zipURL.lastPathComponent, "내 압축.zip")
        _ = try assertValid(r.zipURL)
        // 같은 이름 → ' 2'
        let r2 = try ZipBuilder().build(inputs: [f], options: ZipOptions(outputDirectory: out, baseName: "내 압축"))
        XCTAssertEqual(r2.zipURL.lastPathComponent, "내 압축 2.zip")
        // 이름 자체도 정리: 금지 문자·경로 구분자
        XCTAssertEqual(ZipBuilder.cleanBaseName("a:b/c?.ZIP"), "a_b_c_")
        XCTAssertEqual(ZipBuilder.cleanBaseName("  "), "Archive")
        XCTAssertEqual(ZipBuilder.cleanBaseName("CON"), "_CON")
        let r3 = try ZipBuilder().build(inputs: [f], options: ZipOptions(outputDirectory: out, baseName: "x:y"))
        XCTAssertEqual(r3.zipURL.lastPathComponent, "x_y.zip")
    }

    func testMixedFoldersStructureAndCollision() throws {
        // 서로 다른 폴더에서 온 항목은 모두 zip 맨 위에 놓인다. 이름이 충돌하면 (2)
        let d1 = root.appendingPathComponent("d1"), d2 = root.appendingPathComponent("d2")
        let proj1 = try makeFile("proj/one.txt", text: "1", in: d1).deletingLastPathComponent()
        let proj2 = try makeFile("proj/two.txt", text: "2", in: d2).deletingLastPathComponent()
        let file = try makeFile("note.txt", text: "n", in: d2)
        let r = try ZipBuilder().build(inputs: [proj1, proj2, file])
        let entries = try assertValid(r.zipURL)
        XCTAssertEqual(names(entries), ["proj/", "proj/one.txt", "proj (2)/", "proj (2)/two.txt", "note.txt"])
        XCTAssertEqual(r.zipURL.lastPathComponent, "Archive.zip")
        XCTAssertEqual(r.renamed.count, 1)
        XCTAssertEqual(r.renamed.first?.renamed, "proj (2)")
    }

    func testByteProgressIsMonotonicZeroToOne() throws {
        let top = root.appendingPathComponent("p")
        var rnd = Data(count: 300_000)
        rnd.withUnsafeMutableBytes { for i in 0..<$0.count { $0[i] = UInt8.random(in: 0...255) } }
        try makeFile("a.bin", rnd, in: top)
        try makeFile("b.bin", rnd, in: top)
        try makeFile("empty.txt", Data(), in: top)
        let log = ProgressLog()
        var builder = ZipBuilder()
        builder.progressInterval = 0
        _ = try builder.build(inputs: [top]) { log.add($0) }
        let all = log.items
        XCTAssertGreaterThan(all.count, 5, "청크 단위로 여러 번 불려야 함")
        XCTAssertEqual(all.first?.bytesTotal, 600_000)
        var last: UInt64 = 0
        var lastFraction = 0.0
        for p in all {
            XCTAssertGreaterThanOrEqual(p.bytesDone, last, "줄어듦")
            XCTAssertLessThanOrEqual(p.bytesDone, p.bytesTotal)
            XCTAssertGreaterThanOrEqual(p.fraction, lastFraction)
            last = p.bytesDone; lastFraction = p.fraction
        }
        XCTAssertEqual(all.last?.bytesDone, 600_000)
        XCTAssertEqual(all.last?.fraction, 1.0)
        XCTAssertEqual(all.first!.fraction, 0.0, accuracy: 0.001)
    }

    func testProgressThrottle() throws {
        let top = root.appendingPathComponent("t")
        for i in 0..<200 { try makeFile("f\(i).txt", text: "x", in: top) }
        let log = ProgressLog()
        _ = try ZipBuilder().build(inputs: [top]) { log.add($0) }   // 기본 0.1초 간격
        XCTAssertLessThan(log.items.count, 150, "간격을 두고 불려야 함")
        XCTAssertEqual(log.items.last?.fraction, 1.0, "마지막 호출은 항상 나감")
    }
}

extension ZipBuilderOptionsTests {
    func testOutputInsideTargetDoesNotContainItself() throws {
        let top = root.appendingPathComponent("p")
        try makeFile("a.txt", text: "a", in: top)
        let r = try ZipBuilder().build(inputs: [top], options: ZipOptions(outputDirectory: top, baseName: "self"))
        XCTAssertEqual(r.zipURL.deletingLastPathComponent().standardizedFileURL, top.standardizedFileURL)
        let entries = try assertValid(r.zipURL)
        XCTAssertEqual(names(entries), ["p/", "p/a.txt"], "만드는 zip 자신을 담지 않음")
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: top.path).contains { $0.hasSuffix(".part") })
    }

    func testUnwritableOutputFolderGivesClearError() throws {
        let f = try makeFile("in/a.txt", text: "a")
        let out = root.appendingPathComponent("ro")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: out.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: out.path) }
        XCTAssertThrowsError(try ZipBuilder().build(inputs: [f], options: ZipOptions(outputDirectory: out))) { e in
            guard case ZipError.outputFolder(let url, .notWritable) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(url.standardizedFileURL.path, out.standardizedFileURL.path)
            XCTAssertTrue(e.localizedDescription.contains("permission"), e.localizedDescription)
            XCTAssertTrue(e.localizedDescription.contains("ro"))
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: out.path), [])
        // 없는 폴더
        let missing = root.appendingPathComponent("없음")
        XCTAssertThrowsError(try ZipBuilder().build(inputs: [f], options: ZipOptions(outputDirectory: missing))) { e in
            guard case ZipError.outputFolder(let url, .missing) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(url.standardizedFileURL.path, missing.standardizedFileURL.path)
            XCTAssertTrue(e.localizedDescription.contains("could not be found"))
            XCTAssertTrue(e.localizedDescription.contains("없음"))
        }
    }

    func testAliasInputsAreDeduplicated() throws {
        let top = root.appendingPathComponent("p")
        try makeFile("a.txt", text: "a", in: top)
        let alt = URL(fileURLWithPath: top.resolvingSymlinksInPath().path)
        try XCTSkipIf(alt.path == top.path, "이 환경의 임시 폴더는 링크를 거치지 않음")
        let r = try ZipBuilder().build(inputs: [top, alt])
        XCTAssertEqual(names(try assertValid(r.zipURL)), ["p/", "p/a.txt"])
    }
}

final class PathKeyTests: XCTestCase {
    func testCaseSensitivityIsInjectableAndPreservedOnSensitiveVolumes() {
        let a = URL(fileURLWithPath: "/tmp/zfw-case/Proj")
        let b = URL(fileURLWithPath: "/tmp/zfw-case/proj")
        XCTAssertEqual(PathKey.key(a, caseSensitive: { _ in false }), PathKey.key(b, caseSensitive: { _ in false }),
                       "구분하지 않는 볼륨에서는 같은 열쇠")
        XCTAssertNotEqual(PathKey.key(a, caseSensitive: { _ in true }), PathKey.key(b, caseSensitive: { _ in true }),
                          "구분하는 볼륨에서는 대소문자를 보존")
        // 실제 볼륨 판정은 던지지 않고 값을 돌려준다(없는 폴더는 가장 가까운 상위 폴더로 본다)
        _ = PathKey.volumeIsCaseSensitive(URL(fileURLWithPath: "/tmp/없는/폴더"))
    }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [ZipProgress] = []
    func add(_ p: ZipProgress) { lock.lock(); list.append(p); lock.unlock() }
    var items: [ZipProgress] { lock.lock(); defer { lock.unlock() }; return list }
}

// MARK: - 저장 폴더 고르기

@MainActor
final class ChooseCustomDirectoryTests: XCTestCase {
    func testPickedFolderIsApplied() {
        let dir = URL(fileURLWithPath: "/tmp/zfw-picked")
        var calls = 0
        let m = TargetListModel(folderPicker: { calls += 1; return dir })
        XCTAssertTrue(m.chooseCustomDirectory())
        XCTAssertEqual(calls, 1, "창은 정확히 한 번")
        XCTAssertEqual(m.customDirectory, dir)
        XCTAssertEqual(m.saveKind, .custom)
    }

    func testAlreadyCustomStillOpensPicker() {
        let first = URL(fileURLWithPath: "/tmp/zfw-a")
        let second = URL(fileURLWithPath: "/tmp/zfw-b")
        var queue = [first, second]
        var calls = 0
        let m = TargetListModel(folderPicker: { calls += 1; return queue.removeFirst() })
        m.chooseCustomDirectory()
        XCTAssertEqual(m.saveKind, .custom)
        XCTAssertTrue(m.chooseCustomDirectory())
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(m.customDirectory, second)
    }

    func testCancelChangesNothing() {
        var calls = 0
        let m = TargetListModel(folderPicker: { calls += 1; return nil })
        m.saveKind = .desktop
        XCTAssertFalse(m.chooseCustomDirectory())
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(m.saveKind, .desktop)
        XCTAssertNil(m.customDirectory)

        // 이미 .custom 인 상태에서 취소해도 그대로
        let kept = URL(fileURLWithPath: "/tmp/zfw-kept")
        m.saveKind = .custom
        m.customDirectory = kept
        XCTAssertFalse(m.chooseCustomDirectory())
        XCTAssertEqual(m.saveKind, .custom)
        XCTAssertEqual(m.customDirectory, kept)
    }
}
