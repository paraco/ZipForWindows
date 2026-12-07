import SwiftUI

/// 가운데 세로 버튼 줄(› 추가, ‹ 빼기).
struct TransferColumn: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var target: TargetListModel
    @ObservedObject var zip: ZipViewModel

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Button {
                target.add(Array(browser.selection))
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.graphite)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.orange))
                    .opacity(browser.selection.isEmpty ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            .disabled(browser.selection.isEmpty)
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .help("고른 항목을 압축 대상에 추가 (⌥⌘→)")
            .accessibilityLabel("고른 항목을 압축 대상에 추가")

            Button {
                target.remove(target.selection)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.concrete)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
                    .opacity(target.selection.isEmpty || zip.isWorking ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            .disabled(target.selection.isEmpty || zip.isWorking)
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .help("고른 항목을 압축 대상에서 빼기 (⌥⌘←)")
            .accessibilityLabel("고른 항목을 압축 대상에서 빼기")
            Spacer()
        }
        .frame(width: 34)
        .background(Theme.graphite)
    }
}

/// 오른쪽 칸: 압축 대상 목록 + 이름·저장 설정 + 압축 버튼.
struct TargetPane: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var target: TargetListModel
    @ObservedObject var zip: ZipViewModel
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ZStack {
                if target.items.isEmpty { emptyState } else { list }
            }
            .frame(maxHeight: .infinity)
            if let notice = target.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(Theme.orangeLight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Theme.orange.opacity(0.1))
                    .transition(.opacity)
            }
            Divider()
            TargetSettings(browser: browser, target: target, zip: zip)
        }
        .animation(Theme.animation, value: target.notice)
        .background(Theme.pane)
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .strokeBorder(Theme.orange, lineWidth: targeted ? 2 : 0))
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter { $0.isFileURL }
            guard !files.isEmpty else { return false }
            // 하나도 못 넣으면 이유가 알림으로 나온다(거절 표시도 함께)
            return target.add(files) > 0
        } isTargeted: { targeted = $0 }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("압축 대상").font(.headline).foregroundStyle(Theme.concrete)
            Spacer()
            if target.items.isEmpty {
                EmptyView()
            } else {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.7))
                Button("모두 빼기") { target.removeAll() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Theme.orangeLight)
                    .disabled(zip.isWorking)
                    .accessibilityLabel("압축 대상 모두 빼기")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
    }

    private var summary: String {
        let n = target.items.count
        switch target.totalState {
        case .known(let total): return "\(n)개 · \(Format.size(total))"
        case .calculating: return "\(n)개 · 계산 중…"
        case .unavailable: return "\(n)개 · 크기 계산 못 함"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.zipper")
                .font(.system(size: 34))
                .foregroundStyle(Theme.orange)
                .accessibilityHidden(true)
            Text("왼쪽에서 끌어 놓거나 › 를 누르세요")
                .font(.headline)
                .foregroundStyle(Theme.concrete)
                .multilineTextAlignment(.center)
            Text("Finder 에서 끌어 놓아도 됩니다")
                .font(.caption)
                .foregroundStyle(Theme.concrete.opacity(0.65))
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(targeted ? Theme.orange : Theme.steel,
                              style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .padding(12))
        .accessibilityElement(children: .combine)
    }

    private var list: some View {
        List(selection: $target.selection) {
            ForEach(target.items) { item in
                TargetRow(item: item, size: target.sizes[item.url] ?? .calculating, locked: zip.isWorking) {
                    target.remove([item.url])
                }
            }
            Text("여기로 끌어 놓아 추가")
                .font(.caption)
                .foregroundStyle(Theme.concrete.opacity(0.5))
                .frame(maxWidth: .infinity, minHeight: 34)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Theme.steel, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .listRowSeparator(.hidden)
                .selectionDisabled()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onDeleteCommand { target.remove(target.selection) }
        .accessibilityLabel("압축 대상 목록")
    }
}

private struct TargetRow: View {
    let item: TargetItem
    let size: SizeState
    let locked: Bool
    let onRemove: () -> Void

    private var sizeText: String {
        switch size {
        case .known(let n): return Format.size(n)
        case .calculating: return "…"
        case .unavailable: return "계산 못 함"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: IconCache.icon(forPath: item.url.path))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.concrete)
                Text(item.parentPath)
                    .font(.caption2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.concrete.opacity(0.5))
            }
            Spacer(minLength: 4)
            Text(sizeText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.concrete.opacity(0.7))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.concrete.opacity(locked ? 0.25 : 0.7))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .help("압축 대상에서 빼기")
            .accessibilityLabel("\(item.name) 빼기")
        }
        .help(item.url.path)
        .accessibilityElement(children: .contain)
    }
}
