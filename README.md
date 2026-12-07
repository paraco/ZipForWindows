# 윈도우용 압축 (ZipForWindows)

macOS 에서 압축한 zip 을 Windows 에서 풀면 파일이 빠지거나 이름이 깨지는 문제를 막는 macOS 앱입니다.
파일·폴더를 창이나 Dock 아이콘에 끌어다 놓으면 Windows 에서 안전하게 풀리는 zip 을 만들어 줍니다.

## 무엇을 고치나
- macOS 기본 압축은 zip 에 UTF-8 플래그(비트 11)를 넣지 않습니다 → 항상 켭니다(로컬 헤더·중앙 디렉터리 양쪽).
- 한글 이름이 NFD(자모 분리)로 저장됩니다 → NFC 로 바꿉니다.
- Windows 에서 쓸 수 없는 이름 → 아래 규칙으로 고칩니다.

## 이름 정리 규칙 (zip 안의 경로에만 적용, 원본은 그대로)
1. 경로의 각 부분을 NFC 로 정규화합니다.
2. `< > : " | ? * \` 와 제어문자(0x00~0x1F)는 `_` 로 바꿉니다.
3. 끝의 공백·마침표는 `_` 로 바꿉니다.
4. 첫 마침표 앞 이름이 예약 이름(CON, PRN, AUX, NUL, COM1~9, LPT1~9, 대소문자 무시)이면 앞에 `_` 를 붙입니다.
5. 같은 폴더 안에서 대소문자를 무시하고 이름이 겹치면 뒤쪽 항목에 ` (2)` 등을 확장자 앞에 붙입니다.
6. 전체 경로가 200자를 넘으면 경고만 합니다(Windows 의 260자 제한에 가까움).

바뀐 이름·건너뛴 항목·경고는 완료 화면에 모두 나옵니다(NFC 정규화만 일어난 이름은 목록 대신 요약에 개수로만 나옵니다). `._*`, `.DS_Store`, `__MACOSX` 는 넣지 않고,
심볼릭 링크는 따라가지 않고 건너뜁니다. 그 밖의 숨김 파일(`.gitignore` 등)은 넣습니다.

## 출력
- 첫 항목의 상위 폴더에 만듭니다. 항목이 하나면 `<이름>.zip`, 여럿이면 `압축.zip`.
- 같은 이름이 있으면 덮어쓰지 않고 `<이름> 2.zip`, `<이름> 3.zip` 으로 만듭니다.
- 임시 이름(`.<이름>.zip.part`)으로 쓰고 성공하면 이름을 바꿉니다. 실패하면 임시 파일을 지웁니다.
- 담긴 파일이 하나도 없으면(예: `.DS_Store` 만 든 폴더, 빈 폴더만 고른 경우) 오류로 처리합니다.

## 한계
- **zip64 미지원.** 파일 하나·압축 크기·오프셋·전체 크기가 4 GB(0xFFFFFFFF) 이상이거나 항목이 65,535개를 넘으면 오류로 멈춥니다.
- **Windows 실기 미확인.** macOS 의 `unzip`(-t 와 풀기)·Python `zipfile` 로만 검증했습니다.
- 확장 속성·리소스 포크·소유자 정보는 담지 않습니다(파일 모드는 644, 원본이 실행 파일이면 755 로만 기록).
- 대소문자 충돌 비교는 `lowercased()` 기준이라 σ/ς 같은 특수한 대소문자 규칙까지는 Windows 와 똑같지 않습니다.
- zip 의 "만든 호스트" 는 Unix(version made by 0x031E)로 쓰고 external attributes 에 Unix 모드(폴더 755, 파일 644, 원본이 실행 파일이면 755)를 넣습니다. 소유자·시각 확장 필드·심볼릭 링크는 담지 않습니다.

## 빌드·시험
```
xcodebuild -project ZipForWindows.xcodeproj -scheme ZipForWindows -configuration Debug -derivedDataPath build build
xcodebuild -project ZipForWindows.xcodeproj -scheme ZipForWindows -configuration Debug -derivedDataPath build test
```
- macOS 14 이상, 외부 패키지 없음, 샌드박스 끔(어떤 폴더에든 zip 을 쓰기 위해), 서명은 로컬용(`-`).
- Dock 에 끌어다 놓기는 `Config/Info.plist` 의 문서 형식 선언(`public.item`, `public.folder`)으로 동작합니다.
