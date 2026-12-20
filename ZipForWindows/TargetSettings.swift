import SwiftUI
import AppKit

private struct PreviewKey: Hashable {
    let keys: [String]
    let name: String?
    let kind: SaveKind
    let custom: URL?
    let folder: String
    let phase: ZipViewModel.Phase
}

/// 압축 대상 칸 아래 설정: 이름, 저장 위치, 압축 버튼.
struct TargetSettings: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var target: TargetListModel
    @ObservedObject var zip: ZipViewModel

    private var nameBinding: Binding<String> {
        Binding(
            get: { target.effectiveName(currentFolder: browser.currentURL) },
            set: { target.customName = $0 })
    }

    /// `.custom` 을 고르면 폴더 고르기 창을 연다(취소하면 선택은 그대로).
    private var saveKindBinding: Binding<SaveKind> {
        Binding(
            get: { target.saveKind },
            set: { new in
                if new == .custom { target.chooseCustomDirectory() }
                else { target.saveKind = new }
            })
    }

    /// 저장 폴더 문제로 실패했고, 지금 미리보기의 저장 폴더가 그 폴더와 같을 때만 true.
    private func isFailedFolder(_ previewURL: URL) -> Bool {
        guard case .failed(let f) = zip.state, let bad = f.saveFolder else { return false }
        return PathKey.key(previewURL.deletingLastPathComponent()) == PathKey.key(bad)
    }

    var body: some View {
        let preview = target.preview
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Name").font(.caption).foregroundStyle(Theme.concrete.opacity(0.65)).frame(width: 28, alignment: .leading)
                HStack(spacing: 0) {
                    TextField("Archive", text: nameBinding)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Theme.concrete)
                        .accessibilityLabel("Zip name")
                    Text(".zip").foregroundStyle(Theme.concrete.opacity(0.5))
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.graphite))
                .disabled(zip.isWorking)
            }
            if let preview {
                Text(preview.collided
                     ? String(localized: "A file with that name exists, so it will be named '\(preview.url.lastPathComponent)'")
                     : String(localized: "File to create: \(preview.url.lastPathComponent)"))
                    .font(.caption)
                    .foregroundStyle(preview.collided ? Theme.orangeLight : Theme.concrete.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 36)
            }
            HStack(spacing: 8) {
                Text("Save").font(.caption).foregroundStyle(Theme.concrete.opacity(0.65)).frame(width: 28, alignment: .leading)
                Picker("Save", selection: saveKindBinding) {
                    ForEach(SaveKind.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .disabled(zip.isWorking)
                .accessibilityLabel("Save location")
            }
            if let preview {
                Text(preview.url.deletingLastPathComponent().path)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 36)
                    .help(preview.url.deletingLastPathComponent().path)
                if isFailedFolder(preview.url) {
                    Label("Can’t save to this folder", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(Theme.live)
                        .padding(.leading, 36)
                }
            }
            Button {
                zip.start(target.urls, options: target.options(currentFolder: browser.currentURL))
            } label: {
                Label("Compress", systemImage: "doc.zipper")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FilledButtonStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(target.items.isEmpty || zip.isWorking)
            .accessibilityLabel("Run compression")
        }
        .padding(12)
        // 대상·이름·저장 위치·왼쪽 폴더·작업 상태가 바뀔 때만 미리보기를 다시 계산한다(그릴 때마다 디스크를 보지 않는다)
        .task(id: PreviewKey(
            keys: target.items.map(\.key), name: target.customName, kind: target.saveKind,
            custom: target.customDirectory, folder: browser.currentURL.path, phase: zip.phase)) {
            target.refreshPreview(currentFolder: browser.currentURL)
        }
    }
}
