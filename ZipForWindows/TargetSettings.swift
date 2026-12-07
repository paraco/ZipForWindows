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

    var body: some View {
        let preview = target.preview
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("이름").font(.caption).foregroundStyle(Theme.concrete.opacity(0.65)).frame(width: 28, alignment: .leading)
                HStack(spacing: 0) {
                    TextField("압축", text: nameBinding)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Theme.concrete)
                        .accessibilityLabel("zip 이름")
                    Text(".zip").foregroundStyle(Theme.concrete.opacity(0.5))
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.graphite))
                .disabled(zip.isWorking)
            }
            if let preview {
                Text(preview.collided
                     ? "같은 이름이 있어 '\(preview.url.lastPathComponent)' 으로 만듭니다"
                     : "만들 파일: \(preview.url.lastPathComponent)")
                    .font(.caption)
                    .foregroundStyle(preview.collided ? Theme.orangeLight : Theme.concrete.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 36)
            }
            HStack(spacing: 8) {
                Text("저장").font(.caption).foregroundStyle(Theme.concrete.opacity(0.65)).frame(width: 28, alignment: .leading)
                Picker("저장", selection: $target.saveKind) {
                    ForEach(SaveKind.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .disabled(zip.isWorking)
                .accessibilityLabel("저장 위치")
            }
            if let preview {
                Text(preview.url.deletingLastPathComponent().path)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 36)
                    .help(preview.url.deletingLastPathComponent().path)
            }
            Button {
                zip.start(target.urls, options: target.options(currentFolder: browser.currentURL))
            } label: {
                Label("압축", systemImage: "doc.zipper")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(FilledButtonStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(target.items.isEmpty || zip.isWorking)
            .accessibilityLabel("압축 실행")
        }
        .padding(12)
        .onChange(of: target.saveKind) { old, new in
            guard new == .custom else { return }
            if let dir = pickFolder() { target.customDirectory = dir }
            else { target.saveKind = old == .custom ? .source : old }
        }
        // 대상·이름·저장 위치·왼쪽 폴더·작업 상태가 바뀔 때만 미리보기를 다시 계산한다(그릴 때마다 디스크를 보지 않는다)
        .task(id: PreviewKey(
            keys: target.items.map(\.key), name: target.customName, kind: target.saveKind,
            custom: target.customDirectory, folder: browser.currentURL.path, phase: zip.phase)) {
            target.refreshPreview(currentFolder: browser.currentURL)
        }
    }

    private func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "선택"
        panel.message = "zip 을 저장할 폴더를 고르세요"
        return panel.runModal() == .OK ? panel.url : nil
    }
}
