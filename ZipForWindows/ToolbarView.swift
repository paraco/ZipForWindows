import SwiftUI

/// 맨 위 한 줄: 심볼·제목, 뒤로/앞으로/위로, 경로 막대, 검색.
struct ToolbarView: View {
    @ObservedObject var browser: BrowserModel
    @Binding var sidebarVisible: Bool
    var focus: FocusState<PaneFocus?>.Binding

    private var crumbs: [(name: String, url: URL)] {
        var out: [(String, URL)] = []
        var u = browser.currentURL
        while true {
            let name = u.path == "/" ? FileManager.default.displayName(atPath: "/") : u.lastPathComponent
            out.insert((name, u), at: 0)
            if u.path == "/" { break }
            u = u.deletingLastPathComponent()
        }
        return out
    }

    var body: some View {
        HStack(spacing: 10) {
            // 제목줄을 숨겼으므로 신호등 버튼 자리를 비워 둔다
            Color.clear.frame(width: 62, height: 1)
            RoundedRectangle(cornerRadius: 6)
                .fill(Theme.graphite)
                .frame(width: 28, height: 28)
                .overlay {
                    Image("MoruSymbol")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .foregroundStyle(Theme.orange)
                }
                .accessibilityHidden(true)
            Text("Zip for Windows")
                .font(.headline)
                .foregroundStyle(Theme.concrete)
                .fixedSize()

            toolButton("sidebar.left", "Show or Hide Sidebar") { sidebarVisible.toggle() }
            HStack(spacing: 2) {
                toolButton("chevron.left", "Back", enabled: browser.canGoBack) { browser.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                toolButton("chevron.right", "Forward", enabled: browser.canGoForward) { browser.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
                toolButton("chevron.up", "Up", enabled: browser.canGoUp) { browser.goUp() }
                    .keyboardShortcut(.upArrow, modifiers: .command)
            }

            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { i, c in
                        if i > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.steel)
                                .accessibilityHidden(true)
                        }
                        Button(c.name) { browser.go(to: c.url) }
                            .buttonStyle(.plain)
                            .foregroundStyle(i == crumbs.count - 1 ? Theme.concrete : Theme.concrete.opacity(0.65))
                            .font(.callout)
                            .padding(.horizontal, 4)
                            .fixedSize()   // 이름을 줄이지 않는다(넘치면 막대가 끝으로 스크롤된다)
                            .id(i == crumbs.count - 1 ? "last" : "crumb\(i)")
                            .accessibilityLabel("Path \(c.name)")
                    }
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.graphite))
            .frame(maxWidth: .infinity)
            // 현재 폴더(마지막 칸)가 항상 보이게 끝으로 스크롤한다
            .onAppear { scrollToEnd(proxy) }
            .onChange(of: browser.currentURL) { _, _ in scrollToEnd(proxy) }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.steel)
                    .accessibilityHidden(true)
                TextField("Search in This Folder", text: $browser.searchText)
                    .textFieldStyle(.plain)
                    .focused(focus, equals: .search)
                    .foregroundStyle(Theme.concrete)
                    .accessibilityLabel("Search by name in this folder")
                if !browser.searchText.isEmpty {
                    Button { browser.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.steel)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 200, height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.graphite))
            .background(
                Button("") { focus.wrappedValue = .search }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .padding(.trailing, 12)
        .padding(.leading, 8)
        .frame(height: 32)
        .background(Theme.raised)
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo("last", anchor: .trailing) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { proxy.scrollTo("last", anchor: .trailing) }
    }

    private func toolButton(_ symbol: String, _ label: LocalizedStringKey, enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.concrete : Theme.steel)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}
