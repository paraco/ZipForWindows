import Foundation

/// zip 안 경로의 각 부분(폴더·파일 이름 하나)을 Windows 에서 쓸 수 있게 고친다.
/// 원본 파일은 건드리지 않는다. 순수 함수만 있다.
nonisolated enum NameSanitizer {
    /// Windows 에서 쓸 수 없는 문자 (제어문자는 따로 본다).
    static let forbiddenScalars: Set<Unicode.Scalar> = ["<", ">", ":", "\"", "|", "?", "*", "\\"]

    /// 예약 이름 (대소문자 무시).
    static let reservedNames: Set<String> = {
        var s: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for i in 1...9 { s.insert("COM\(i)"); s.insert("LPT\(i)") }
        return s
    }()

    /// 두 문자열이 유니코드 스칼라까지 같은지. Swift 의 `==` 는 정규화가 달라도 같다고 하므로 쓸 수 없다.
    static func sameScalars(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// 이름 하나를 정리한다. 반환: 새 이름, 바꾼 이유 목록(안 바꿨으면 빈 배열).
    /// `nfcApplied` 는 NFC 정규화로 스칼라가 달라졌는지(이유 목록에는 넣지 않는다 — '바뀐 이름' 으로 보이지 않게 따로 센다).
    static func sanitize(_ original: String) -> (name: String, reasons: [String], nfcApplied: Bool) {
        var reasons: [String] = []

        // 1. NFC
        let composed = nfc(original)
        let nfcApplied = !sameScalars(composed, original)

        // 2. 금지 문자·제어문자
        var scalars: [Unicode.Scalar] = []
        var hadForbidden = false
        var hadControl = false
        for u in composed.unicodeScalars {
            if forbiddenScalars.contains(u) {
                scalars.append("_"); hadForbidden = true
            } else if u.value < 0x20 {
                scalars.append("_"); hadControl = true
            } else {
                scalars.append(u)
            }
        }
        if hadForbidden { reasons.append(String(localized: "Replaced Windows-forbidden characters (< > : \" | ? * \\) with _")) }
        if hadControl { reasons.append(String(localized: "Replaced control characters with _")) }

        // 3. 끝의 공백·마침표
        var trailingFixed = false
        var i = scalars.count
        while i > 0, scalars[i - 1] == " " || scalars[i - 1] == "." {
            scalars[i - 1] = "_"
            i -= 1
            trailingFixed = true
        }
        if trailingFixed { reasons.append(String(localized: "Replaced trailing spaces and periods with _ (Windows doesn’t allow them)")) }

        var name = String(String.UnicodeScalarView(scalars))

        // 4. 예약 이름 (첫 마침표 앞 부분, 대소문자 무시)
        let stem: Substring
        if let dot = name.firstIndex(of: ".") { stem = name[name.startIndex..<dot] } else { stem = name[...] }
        let stemTrimmed = stem.trimmingCharacters(in: .whitespaces)
        if reservedNames.contains(stemTrimmed.uppercased()) {
            name = "_" + name
            reasons.append(String(localized: "Added _ in front because it is a Windows reserved name"))
        }

        return (nfc(name), reasons, nfcApplied)
    }

    /// 확장자 앞에 ` (n)` 을 붙인다. 점으로 시작하는 이름(.gitignore)은 통째로 이름으로 본다.
    static func withSuffix(_ name: String, _ n: Int) -> String {
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            let base = name[name.startIndex..<dot]
            let ext = name[dot...]
            return "\(base) (\(n))\(ext)"
        }
        return "\(name) (\(n))"
    }
}
