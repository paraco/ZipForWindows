import XCTest
import AppKit
@testable import ZipForWindows

// MARK: - 화면 상태·자산 시험

@MainActor
final class ZipViewModelTests: XCTestCase {
    var root: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("zfw-vm-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    func waitUntil(_ model: ZipViewModel, timeout: TimeInterval = 10, _ cond: (ZipViewModel) -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !cond(model) {
            if Date() > end { XCTFail("상태 전이를 기다리다 시간 초과: \(model.phase)"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testIdleToWorkingToFinishedAndReset() async throws {
        let f = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: f)
        let model = ZipViewModel()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.start([f]))
        XCTAssertEqual(model.phase, .working)
        try await waitUntil(model) { !$0.isWorking }
        guard case .finished(let r) = model.state else { return XCTFail("\(model.phase)") }
        XCTAssertEqual(r.fileCount, 1)
        XCTAssertEqual(model.phase, .finished)
        model.reset()
        XCTAssertEqual(model.phase, .idle)
    }

    func testFailedThenReset() async throws {
        let d = root.appendingPathComponent("onlymeta")
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: d.appendingPathComponent(".DS_Store"))
        let model = ZipViewModel()
        XCTAssertTrue(model.start([d]))
        try await waitUntil(model) { !$0.isWorking }
        guard case .failed(let failure) = model.state else { return XCTFail("\(model.phase)") }
        XCTAssertFalse(failure.message.isEmpty)
        XCTAssertNil(failure.saveFolder, "저장 폴더 문제가 아니면 nil")
        model.reset()
        XCTAssertEqual(model.phase, .idle)
    }

    func testSaveFolderFailureCarriesFolder() async throws {
        let f = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: f)
        let missing = root.appendingPathComponent("없는폴더")
        let model = ZipViewModel()
        XCTAssertTrue(model.start([f], options: ZipOptions(outputDirectory: missing)))
        try await waitUntil(model) { !$0.isWorking }
        guard case .failed(let failure) = model.state else { return XCTFail("\(model.phase)") }
        XCTAssertEqual(failure.saveFolder?.standardizedFileURL.path, missing.standardizedFileURL.path)
        XCTAssertTrue(failure.message.contains("없는폴더"))
    }

    func testOtherErrorHasNoSaveFolder() async throws {
        let model = ZipViewModel(runner: { _, _, _ in throw ZipError.noFiles })
        XCTAssertTrue(model.start([root.appendingPathComponent("a.txt")]))
        try await waitUntil(model) { !$0.isWorking }
        guard case .failed(let failure) = model.state else { return XCTFail("\(model.phase)") }
        XCTAssertNil(failure.saveFolder)
    }

    func testCancelAndBusyNotice() async throws {
        // 취소될 때까지 도는 가짜 작업으로 결정적으로 시험한다
        let model = ZipViewModel(runner: { _, _, progress in
            progress(ZipProgress(current: "a.txt", done: 0, total: 1))
            while !Task.isCancelled { usleep(2_000) }
            throw ZipError.cancelled
        })
        let f = root.appendingPathComponent("a.txt")
        XCTAssertTrue(model.start([f]))
        XCTAssertEqual(model.phase, .working)
        // 작업 중 새 입력은 시작하지 않고 안내만
        XCTAssertFalse(model.start([f]))
        XCTAssertNotNil(model.busyNotice)
        XCTAssertTrue(model.busyNotice!.contains("Compression is in progress"))
        model.reset()                          // 작업 중에는 빈 상태로 돌아가지 않는다
        XCTAssertEqual(model.phase, .working)
        model.cancel()
        try await waitUntil(model) { !$0.isWorking }
        XCTAssertEqual(model.phase, .cancelled)
        XCTAssertNil(model.busyNotice)
        model.reset()
        XCTAssertEqual(model.phase, .idle)
    }

    func testCancelAndWaitReturnsAfterCancelled() async throws {
        let model = ZipViewModel(runner: { _, _, _ in
            while !Task.isCancelled { usleep(2_000) }
            throw ZipError.cancelled
        })
        XCTAssertTrue(model.start([root]))
        await model.cancelAndWait()
        try await waitUntil(model) { !$0.isWorking }
        XCTAssertEqual(model.phase, .cancelled)
    }
}

/// 브랜드 심볼(currentColor SVG)이 템플릿 이미지로 실제 그려지는지(투명하지 않은지) 확인한다.
final class BrandAssetTests: XCTestCase {
    func testSymbolRendersAsTemplate() throws {
        let img = try XCTUnwrap(NSImage(named: "MoruSymbol"), "자산 카탈로그에 MoruSymbol 이 없음")
        XCTAssertTrue(img.isTemplate, "템플릿 이미지가 아님")
        let px = 96
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        var opaque = 0
        for y in 0..<px { for x in 0..<px where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { opaque += 1 } }
        XCTAssertGreaterThan(opaque, 300, "심볼이 거의 그려지지 않음(currentColor 미지원?): \(opaque)")
    }

    func testAppIconAssetsExist() {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ZipForWindows/Assets.xcassets/AppIcon.appiconset")
        for base in [16, 32, 128, 256, 512] {
            for suffix in ["", "@2x"] {
                let f = dir.appendingPathComponent("icon_\(base)x\(base)\(suffix).png")
                XCTAssertTrue(FileManager.default.fileExists(atPath: f.path), f.lastPathComponent)
            }
        }
    }
}
