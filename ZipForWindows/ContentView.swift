import SwiftUI
import AppKit

/// 시작 포커스와 ⌘F 를 위한 포커스 대상.
enum PaneFocus: Hashable { case table, search }

/// 두 칸 파일 관리자 틀: 툴바 · (사이드바 | 탐색 | › ‹ | 압축 대상) · 아래 패널.
struct ContentView: View {
    @ObservedObject var browser: BrowserModel
    @ObservedObject var target: TargetListModel
    @ObservedObject var zip: ZipViewModel

    @AppStorage("zfw.panelHeight") private var panelHeight: Double = 200
    @AppStorage("zfw.panelCollapsed") private var panelCollapsed = false
    @AppStorage("zfw.sidebarVisible") private var sidebarVisible = true
    @State private var dragStartHeight: Double?
    @FocusState private var focus: PaneFocus?

    /// 대기 상태는 요약 한 줄(낮게 고정), 진행·완료·실패에서만 기억된 높이로 펼친다.
    private var bottomHeight: Double {
        if panelCollapsed { return 26 }
        return zip.phase == .idle ? 84 : panelHeight
    }

    var body: some View {
        VStack(spacing: 0) {
            ToolbarView(browser: browser, sidebarVisible: $sidebarVisible, focus: $focus)
            Divider()
            HStack(spacing: 0) {
                if sidebarVisible {
                    SidebarView(browser: browser)
                        .frame(width: 170)
                    Divider()
                }
                BrowserView(browser: browser, target: target, focus: $focus)
                    .frame(minWidth: 300, maxWidth: .infinity)
                TransferColumn(browser: browser, target: target, zip: zip)
                TargetPane(browser: browser, target: target, zip: zip)
                    .frame(width: 340)
            }
            .frame(maxHeight: .infinity)
            panelDivider
            BottomPanel(zip: zip, target: target, collapsed: $panelCollapsed)
                .frame(height: bottomHeight)
        }
        .ignoresSafeArea(.container, edges: .top)   // 제목줄을 숨긴 뒤에도 남는 띠를 툴바가 쓰게(신호등과 같은 줄)
        .animation(Theme.animation, value: sidebarVisible)
        .frame(minWidth: 980, idealWidth: 1100, minHeight: 600, idealHeight: 720)
        .background(Theme.graphite)
        .background(WindowConfigurator())
        .defaultFocus($focus, .table)
        .tint(Theme.orange)
        .onChange(of: zip.phase) { _, new in
            if new == .working { panelCollapsed = false }
        }
    }

    /// 아래 패널 높이를 끌어서 조절하는 나눔선(높이는 기억된다).
    private var panelDivider: some View {
        Rectangle()
            .fill(Theme.steel.opacity(0.5))
            .frame(height: 1)
            .overlay(
                Rectangle().fill(Color.clear).frame(height: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { g in
                                guard zip.phase != .idle else { return }
                                if dragStartHeight == nil { dragStartHeight = panelHeight }
                                panelCollapsed = false
                                panelHeight = min(420, max(150, (dragStartHeight ?? 200) - g.translation.height))
                            }
                            .onEnded { _ in dragStartHeight = nil }))
            .accessibilityHidden(true)
    }
}

/// 창 설정: 제목줄을 투명하게 하고 내용이 그 아래까지 오게 하며, 처음 크기를 정하고, 시작 포커스를 목록으로 보낸다.
struct WindowConfigurator: NSViewRepresentable {
    static let sizeKey = "zfw.windowSize"
    static let defaultSize = NSSize(width: 1100, height: 720)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { [weak v] in
            guard let window = v?.window else { return }
            context.coordinator.configure(window)
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    @MainActor
    final class Coordinator {
        private var configured = false
        private var token: NSObjectProtocol?

        func configure(_ window: NSWindow) {
            guard !configured else { return }
            configured = true
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true

            // 처음 크기: 저장해 둔 크기가 있으면 그것, 없으면 1100×720(저장된 SwiftUI 프레임이 최소 크기로 열리는 것을 막는다)
            let d = UserDefaults.standard
            var size = WindowConfigurator.defaultSize
            if let s = d.string(forKey: WindowConfigurator.sizeKey) {
                let n = NSSizeFromString(s)
                if n.width >= window.contentMinSize.width, n.height >= window.contentMinSize.height { size = n }
            }
            window.setContentSize(size)
            if d.string(forKey: WindowConfigurator.sizeKey) == nil { window.center() }
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main
            ) { note in
                guard let w = note.object as? NSWindow else { return }
                UserDefaults.standard.set(NSStringFromSize(w.contentLayoutRect.size), forKey: WindowConfigurator.sizeKey)
            }
            focusTable(window, attempts: 8)
        }

        /// 시작 포커스를 NSTableView(탐색 목록)로. 화면이 만들어지는 시간을 기다리며 몇 번 시도한다.
        private func focusTable(_ window: NSWindow, attempts: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak window] in
                guard let window else { return }
                if let table = Self.findTable(in: window.contentView), window.firstResponder !== table {
                    window.makeFirstResponder(table)
                } else if attempts > 1, Self.findTable(in: window.contentView) == nil {
                    self?.focusTable(window, attempts: attempts - 1)
                }
            }
        }

        static func findTable(in view: NSView?) -> NSTableView? {
            guard let view else { return nil }
            if let t = view as? NSTableView { return t }
            for sub in view.subviews { if let t = findTable(in: sub) { return t } }
            return nil
        }
    }
}
