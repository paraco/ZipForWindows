import XCTest
@testable import ZipForWindows

// MARK: - 화면 문구 번역(영어 기본 + 한국어)

final class LocalizationTests: XCTestCase {
    /// 저장소의 String Catalog 파일(시험 소스 위치에서 찾는다).
    private func catalogURL(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()      // ZipForWindowsTests
            .deletingLastPathComponent()      // 저장소 루트
            .appendingPathComponent("ZipForWindows/\(name)")
    }

    private func loadStrings(_ name: String) throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: catalogURL(name))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["sourceLanguage"] as? String, "en", "\(name): 개발 언어는 영어")
        return try XCTUnwrap(json["strings"] as? [String: [String: Any]])
    }

    /// 모든 키에 한국어 번역이 있고 state 가 translated 인지(빠진 번역이 조용히 영어로 나오지 않게).
    private func assertAllTranslated(_ name: String) throws {
        let strings = try loadStrings(name)
        XCTAssertFalse(strings.isEmpty, "\(name): 키가 없음")
        for (key, entry) in strings.sorted(by: { $0.key < $1.key }) {
            if entry["shouldTranslate"] as? Bool == false { continue }   // 숫자·기호뿐인 문구(번역 대상 아님)
            let ko = (entry["localizations"] as? [String: Any])?["ko"] as? [String: Any]
            let unit = ko?["stringUnit"] as? [String: Any]
            XCTAssertEqual(unit?["state"] as? String, "translated", "\(name): ko 번역 없음 또는 미확정: \(key)")
            XCTAssertFalse((unit?["value"] as? String ?? "").isEmpty, "\(name): ko 값이 비어 있음: \(key)")
        }
    }

    func testLocalizableCatalogHasKoreanForEveryKey() throws {
        try assertAllTranslated("Localizable.xcstrings")
    }

    func testInfoPlistCatalogHasKoreanForEveryKey() throws {
        try assertAllTranslated("InfoPlist.xcstrings")
        let strings = try loadStrings("InfoPlist.xcstrings")
        XCTAssertNotNil(strings["CFBundleDisplayName"], "앱 이름 번역")
    }

    /// 빌드된 앱 번들의 ko.lproj 에서 실제로 한국어가 나오는지.
    func testKoreanBundleReturnsOriginalKoreanText() throws {
        let app = Bundle(for: ZipViewModel.self)
        let path = try XCTUnwrap(app.path(forResource: "ko", ofType: "lproj"), "앱 번들에 ko.lproj 없음")
        let ko = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(ko.localizedString(forKey: "Archive", value: nil, table: nil), "압축")
        XCTAssertEqual(ko.localizedString(forKey: "Zip for Windows", value: nil, table: nil), "윈도우용 압축")
        XCTAssertEqual(ko.localizedString(forKey: "Cancelled.", value: nil, table: nil), "취소했습니다.")
        let fmt = ko.localizedString(forKey: "Items: %lld · Selected: %lld", value: nil, table: nil)
        XCTAssertEqual(String(format: fmt, 3, 1), "3개 항목 · 1개 선택")
        let pct = ko.localizedString(forKey: "Compression: %lld%% smaller", value: nil, table: nil)
        XCTAssertEqual(String(format: pct, 42), "압축률 42% 줄어듦")
    }

    /// 시험은 영어로 돈다(스킴의 TestAction language = en). 화면 문구 함수가 영어를 내는지.
    func testEnglishIsTheDefault() {
        XCTAssertEqual(String(localized: "Archive"), "Archive")
        XCTAssertEqual(ZipError.cancelled.errorDescription, "Cancelled.")
    }
}
