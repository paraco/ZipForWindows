import SwiftUI
import AppKit

/// Dock 아이콘(또는 앱 아이콘)에 파일·폴더를 끌어다 놓으면 여기로 들어온다.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        // Dock 아이콘에 놓은 파일은 대상에 추가만 하고 바로 압축하지 않는다.
        TargetListModel.shared.add(urls.filter { $0.isFileURL })
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard ZipViewModel.shared.isWorking else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Compression is in progress. Quitting will delete the file being created.")
        alert.addButton(withTitle: String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task { @MainActor in
            await ZipViewModel.shared.cancelAndWait()   // 임시 파일(.part)을 지운 뒤에 끝낸다
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct ZipForWindowsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Zip for Windows", id: "workspace") {
            ContentView(browser: BrowserModel.shared, target: TargetListModel.shared, zip: ZipViewModel.shared)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1100, height: 720)
        .windowResizability(.contentMinSize)
        .commands { AppCommands(zip: ZipViewModel.shared) }
    }
}

/// 메뉴 명령. 압축 중에는 파일 고르기를 막는다.
struct AppCommands: Commands {
    @ObservedObject var zip: ZipViewModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Choose Files…") {
                TargetListModel.shared.chooseFiles(startingAt: BrowserModel.shared.currentURL)
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(zip.isWorking)
        }
        CommandGroup(after: .toolbar) {
            Button("Show or Hide Hidden Files") {
                BrowserModel.shared.toggleHidden()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])
        }
    }
}
