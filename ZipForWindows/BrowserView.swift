import SwiftUI

/// 왼쪽 큰 칸: 폴더 내용 Table + 상태줄.
struct BrowserView: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var target: TargetListModel
    var focus: FocusState<PaneFocus?>.Binding

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yy.MM.dd HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            statusLine
        }
        .background(Theme.graphite)
        .background(
            Button("") { browser.enterSelection() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .opacity(0).frame(width: 0, height: 0)
                .accessibilityHidden(true))
    }

    @ViewBuilder
    private var content: some View {
        switch browser.loadState {
        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: "lock.slash")
                    .font(.system(size: 32))
                    .foregroundStyle(Theme.live)
                Text("이 폴더를 읽을 수 없습니다")
                    .font(.headline)
                    .foregroundStyle(Theme.concrete)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if browser.canGoUp {
                    Button("위로") { browser.goUp() }.buttonStyle(OutlineButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loading where browser.visibleItems.isEmpty:
            ProgressView().tint(Theme.orange)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            table
                .overlay {
                    if browser.visibleItems.isEmpty {
                        Text(browser.searchText.isEmpty ? "비어 있는 폴더입니다" : "'\(browser.searchText)' 와 맞는 이름이 없습니다")
                            .foregroundStyle(Theme.concrete.opacity(0.5))
                    }
                }
        }
    }

    private var table: some View {
        Table(of: FileItem.self, selection: $browser.selection, sortOrder: $browser.sortOrder) {
            TableColumn("이름", value: \.name) { item in
                NameCell(item: item)
            }
            .width(min: 120, ideal: 150)
            TableColumn("수정일", value: \.modDateSort) { item in
                Text(item.modDate.map { Self.dateFormatter.string(from: $0) } ?? "--")
                    .foregroundStyle(Theme.concrete.opacity(0.7))
                    .lineLimit(1)
            }
            .width(min: 92, ideal: 100, max: 120)
            TableColumn("크기", value: \.sizeSort) { item in
                Text(Format.size(item.size))
                    .monospacedDigit()
                    .foregroundStyle(Theme.concrete.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 54, ideal: 58, max: 90)
            TableColumn("종류", value: \.kind) { item in
                Text(item.kind)
                    .foregroundStyle(Theme.concrete.opacity(0.7))
                    .lineLimit(1)
            }
            .width(min: 50, ideal: 60, max: 140)
        } rows: {
            ForEach(browser.visibleItems) { item in
                TableRow(item)
                    .itemProvider { NSItemProvider(object: item.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: URL.self) { ids in
            if !ids.isEmpty {
                Button("압축 대상에 추가") { target.add(Array(ids)) }
                if ids.count == 1, let item = browser.visibleItems.first(where: { $0.url == ids.first }), item.isDirectory {
                    Button("열기") { browser.enter(item) }
                }
            }
        } primaryAction: { ids in
            // 폴더는 들어가고, 파일은 대상에 추가한다.
            guard let id = ids.first, let item = browser.visibleItems.first(where: { $0.url == id }) else { return }
            if item.isDirectory { browser.enter(item) } else { target.add([item.url]) }
        }
        .scrollContentBackground(.hidden)
        .tint(Theme.orange)
        .focused(focus, equals: .table)
        .accessibilityLabel("폴더 내용")
    }

    private var statusLine: some View {
        HStack(spacing: 12) {
            Text("\(browser.totalCount)개 항목 · \(browser.selection.count)개 선택")
                .foregroundStyle(Theme.concrete.opacity(0.7))
            Spacer()
            HStack(spacing: 4) {
                Text("●").foregroundStyle(Theme.orange)
                Text("표시는 Windows 에서 이름이 바뀝니다")
                    .foregroundStyle(Theme.concrete.opacity(0.7))
            }
            .accessibilityElement(children: .combine)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Theme.raised.opacity(0.6))
    }
}

private struct NameCell: View {
    let item: FileItem

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(for: item))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(item.isHidden ? Theme.concrete.opacity(0.5) : Theme.concrete)
            if !item.renameReasons.isEmpty {
                Text("●")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.orange)
                    .help("Windows 에서 이름이 바뀝니다: " + item.renameReasons.joined(separator: "; "))
                    .accessibilityLabel("Windows 에서 이름이 바뀝니다")
            }
        }
    }
}
