import SwiftUI
import AppKit

struct SidebarEntry: Identifiable, Hashable {
    var id: String { name + "\u{1}" + url.path }
    let name: String
    let symbol: String
    let url: URL
}

/// 마운트된 볼륨 목록. 꽂고 뺄 때 갱신된다.
@MainActor
final class VolumeList: ObservableObject {
    @Published private(set) var volumes: [SidebarEntry] = []
    private var tokens: [NSObjectProtocol] = []

    init() {
        refresh()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    deinit {
        for t in tokens { NSWorkspace.shared.notificationCenter.removeObserver(t) }
    }

    func refresh() {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey, .volumeIsInternalKey],
            options: [.skipHiddenVolumes]) ?? []
        volumes = urls.map { u in
            let v = try? u.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeIsInternalKey])
            let name = v?.volumeLocalizedName ?? u.lastPathComponent
            return SidebarEntry(name: name, symbol: (v?.volumeIsInternal ?? true) ? "internaldrive" : "externaldrive", url: u)
        }
    }
}

struct SidebarView: View {
    @ObservedObject var browser: BrowserModel
    @StateObject private var volumes = VolumeList()

    private var favorites: [SidebarEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        func dir(_ d: FileManager.SearchPathDirectory) -> URL { fm.urls(for: d, in: .userDomainMask).first ?? home }
        // 폴더가 없어 홈으로 대체되는 항목은 홈과 겹치므로 뺀다
        let all = [
            SidebarEntry(name: String(localized: "Home"), symbol: "house", url: home),
            SidebarEntry(name: String(localized: "Desktop"), symbol: "menubar.dock.rectangle", url: dir(.desktopDirectory)),
            SidebarEntry(name: String(localized: "Documents"), symbol: "doc", url: dir(.documentDirectory)),
            SidebarEntry(name: String(localized: "Downloads"), symbol: "arrow.down.circle", url: dir(.downloadsDirectory)),
        ]
        var seen = Set<String>()
        return all.filter { seen.insert($0.url.standardizedFileURL.path).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section(String(localized: "Favorites"), favorites)
                if !volumes.volumes.isEmpty { section(String(localized: "Locations"), volumes.volumes) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.graphite)
    }

    private func section(_ title: String, _ entries: [SidebarEntry]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.concrete.opacity(0.5))
                .padding(.leading, 6)
                .padding(.bottom, 2)
            ForEach(entries) { e in
                let selected = browser.currentURL.path == e.url.standardizedFileURL.path
                Button { browser.go(to: e.url) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: e.symbol)
                            .frame(width: 18)
                            .foregroundStyle(selected ? Theme.orange : Theme.concrete.opacity(0.7))
                        Text(e.name)
                            .lineLimit(1)
                            .foregroundStyle(selected ? Theme.concrete : Theme.concrete.opacity(0.85))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? Theme.orange.opacity(0.16) : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sidebar \(e.name)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
