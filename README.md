# Zip for Windows (ZipForWindows)

A macOS app that makes zip files Windows can open cleanly. Zips made with the built-in macOS compressor can lose files or show garbled names when extracted on Windows.
Drag files or folders onto the window or the Dock icon, and the app creates a zip that extracts safely on Windows.

The app's interface is in English and Korean. It follows the macOS language setting.

## What it fixes
- The built-in macOS compressor does not set the UTF-8 flag (bit 11) in the zip. This app always sets it, in both the local headers and the central directory.
- Korean names are stored in NFD (decomposed jamo). This app converts them to NFC.
- Names Windows cannot use are fixed with the rules below.

## Name cleanup rules (applied only to paths inside the zip; the originals are not touched)
1. Each part of the path is normalized to NFC.
2. `< > : " | ? * \` and control characters (0x00–0x1F) are replaced with `_`.
3. Trailing spaces and periods are replaced with `_`.
4. If the name before the first period is a reserved name (CON, PRN, AUX, NUL, COM1–9, LPT1–9, case-insensitive), `_` is added in front.
5. If names in the same folder collide when case is ignored, the later entry gets ` (2)` and so on, before the extension.
6. If the full path is longer than 200 characters, the app only warns (this is close to the Windows 260-character limit).

Renamed names, skipped items and warnings are all shown on the result screen. Names that only went through NFC normalization are not listed; the summary shows their count. `._*`, `.DS_Store` and `__MACOSX` are left out,
and symbolic links are skipped, not followed. Other hidden files (such as `.gitignore`) are included.

## Output
- The zip is created in the parent folder of the first item. With one item it is named `<name>.zip`; with several items it is named `Archive.zip` (`압축.zip` when the Mac's language is Korean).
- If a file with that name already exists, the app does not overwrite it and creates `<name> 2.zip`, `<name> 3.zip` instead.
- The zip is first written under a temporary name (`.<name>.zip.part`) and renamed on success. On failure the temporary file is deleted.
- If no files end up in the zip (for example, a folder holding only `.DS_Store`, or only empty folders were chosen), it is treated as an error.

## Limitations
- **No zip64 support.** If a single file, the compressed size, an offset or the total size reaches 4 GB (0xFFFFFFFF), or there are more than 65,535 entries, the app stops with an error.
- **Not yet tested on a real Windows machine.** Verified only with macOS `unzip` (`-t` and extraction) and Python `zipfile`.
- Extended attributes, resource forks and owner information are not stored (file mode is recorded as 644, or 755 if the original is executable).
- Case-collision checks use `lowercased()`, so special case rules such as σ/ς do not match Windows exactly.
- The zip's "made by" host is written as Unix (version made by 0x031E), and the external attributes hold the Unix mode (folders 755, files 644, or 755 if the original is executable). Owner, extended timestamp fields and symbolic links are not stored.

## Build and test
```
xcodebuild -project ZipForWindows.xcodeproj -scheme ZipForWindows -configuration Debug -derivedDataPath build build
xcodebuild -project ZipForWindows.xcodeproj -scheme ZipForWindows -configuration Debug -derivedDataPath build test
```
- macOS 14 or later, no external packages, sandbox off (so it can write a zip to any folder), local signing only (`-`).
- Dropping onto the Dock icon works through the document type declarations (`public.item`, `public.folder`) in `Config/Info.plist`.

## License
The code is released under the [MIT License](LICENSE).

Brand assets are not covered by the MIT License: the MoruLab name, the logo and symbol files in `Brand/`, and the images in `ZipForWindows/Assets.xcassets/AppIcon.appiconset/` and `ZipForWindows/Assets.xcassets/MoruSymbol.imageset/`. All rights to them are reserved. If you redistribute a modified version, replace them with your own.
