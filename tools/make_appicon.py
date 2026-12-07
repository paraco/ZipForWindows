#!/usr/bin/env python3
"""윈도우용 압축 앱 아이콘 생성 — MoruLab 브랜드 SVG 를 **변환만** 한다(그리지 않는다).

본보기: ~/Projects/NGT_Project/MoruLab_MLOps/console/tools/make_appicon.py ("Studio" 라벨 판).
사본: Brand/morulab-appicon.svg · morulab-symbol*.svg (출처는 Brand/SOURCE.md).

제품 라벨 판 "Zip" (MoruLab 앱 아이콘 — 제품 라벨 판 규격):
  타일 64 px 이상  심볼 84 % (translate(8 -1.6) scale(0.84)) + 아래에 라벨
                   라벨: 가운데 · 기준선 y 93.5 · 크기 14 · Montserrat SemiBold(600) · 흰색 · 자간 0.8
  타일 64 px 미만  라벨 없이 브랜드 기본 배치(심볼 73.81 %)
  심볼 단계        실제 심볼 높이로 고른다 — 56 이상 기본형 · 24~55 축소형 · 16~23 마이크로

쓰는 법:  python3 tools/make_appicon.py
출력:    ZipForWindows/Assets.xcassets/AppIcon.appiconset/ (PNG 10장 + Contents.json)
필요:    rsvg-convert(librsvg) · Montserrat 글꼴(fc-match Montserrat:semibold). 없으면 멈춘다(대체 글꼴 금지).
"""

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "Brand"
SVG = BRAND / "morulab-appicon.svg"
OUT = ROOT / "ZipForWindows" / "Assets.xcassets" / "AppIcon.appiconset"

SYMBOL_RATIO = 0.73810

LABEL = "Zip"
LABEL_MIN_TILE = 64
LABEL_SYMBOL_RATIO = 0.84
LABEL_TRANSFORM = 'transform="translate(8.000 -1.600) scale(0.84000)"'
LABEL_TEXT = ('<text x="50" y="93.5" text-anchor="middle" fill="#FFFFFF" '
              'font-family="Montserrat" font-weight="600" font-size="14" '
              'letter-spacing="0.8">' + LABEL + '</text>')


def labelled(tile: int) -> bool:
    return tile >= LABEL_MIN_TILE


def symbol_for(tile: int) -> Path:
    sym = tile * (LABEL_SYMBOL_RATIO if labelled(tile) else SYMBOL_RATIO)
    if sym >= 56:
        return BRAND / "morulab-symbol.svg"
    if sym >= 24:
        return BRAND / "morulab-symbol-small.svg"
    return BRAND / "morulab-symbol-micro.svg"


def body(svg_path: Path) -> str:
    t = svg_path.read_text(encoding="utf-8")
    start = t.index("</title>") + len("</title>")
    return t[start:t.rindex("</svg>")]


def compose(tile: int) -> str:
    art = SVG.read_text(encoding="utf-8")
    sym = symbol_for(tile)
    if sym.name != "morulab-symbol.svg":
        head = art.index('color="#F26A1B">') + len('color="#F26A1B">')
        tail = art.rindex("</g>")
        art = art[:head] + body(sym) + art[tail:]
    if labelled(tile):
        old = 'transform="translate(13.095 12.649) scale(0.73810)"'
        assert old in art, "원본 아이콘의 심볼 배치가 바뀌었다 — LABEL_TRANSFORM 을 다시 맞춘다"
        art = art.replace(old, LABEL_TRANSFORM)
        art = art[:art.rindex("</svg>")] + "  " + LABEL_TEXT + "\n</svg>\n"
    return art


def rasterize(size: int, dest: Path) -> None:
    tmp = dest.with_suffix(".tmp.svg")
    tmp.write_text(compose(size), encoding="utf-8")
    try:
        subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), str(tmp), "-o", str(dest)],
                       check=True)
    finally:
        tmp.unlink(missing_ok=True)


def check_tools() -> int:
    try:
        subprocess.run(["rsvg-convert", "--version"], check=True, capture_output=True)
    except (FileNotFoundError, subprocess.CalledProcessError):
        print("rsvg-convert 가 없습니다 — brew install librsvg")
        return 1
    try:
        m = subprocess.run(["fc-match", "Montserrat:semibold", "family", "style"],
                           check=True, capture_output=True, text=True).stdout
    except (FileNotFoundError, subprocess.CalledProcessError):
        print("fc-match 를 실행할 수 없어 Montserrat 설치를 확인하지 못했습니다")
        return 1
    if "Montserrat" not in m:
        print(f"Montserrat 글꼴이 없습니다(fc-match 결과: {m.strip()}) — 대체 글꼴로 만들지 않습니다")
        return 1
    return 0


def main() -> int:
    if not SVG.exists():
        print(f"원본을 찾지 못했습니다: {SVG} — Brand/SOURCE.md 참조")
        return 1
    if (rc := check_tools()) != 0:
        return rc

    OUT.mkdir(parents=True, exist_ok=True)
    images = []
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            rasterize(px, OUT / name)
            images.append({"filename": name, "idiom": "mac",
                           "scale": f"{scale}x", "size": f"{base}x{base}"})
            print(f"{name}  {px}px  심볼 {symbol_for(px).name}  라벨 {'있음' if labelled(px) else '없음'}")
    (OUT / "Contents.json").write_text(
        json.dumps({"images": images, "info": {"author": "xcode", "version": 1}},
                   ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
