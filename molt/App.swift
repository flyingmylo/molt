import SwiftUI

@main
struct MoltApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appDelegate.store)
                .frame(minWidth: 640, minHeight: 400)
        }
        .defaultSize(width: 760, height: 520)
        .commands {
            CommandGroup(after: .newItem) {
                Button("添加 NCM 文件…") { appDelegate.store.addFilesViaPanel() }
                    .keyboardShortcut("o")
                Button("添加文件夹…") { appDelegate.store.addFolderViaPanel() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
        Settings {
            SettingsView()
                .environment(appDelegate.store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = ConversionStore()

    func application(_ application: NSApplication, open urls: [URL]) {
        store.add(urls: urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard store.isRunning else { return .terminateNow }
        let a = NSAlert()
        a.messageText = "正在转换，现在退出吗？"
        a.informativeText = "正在处理的文件会中断，留下的临时文件下次启动时会自动清理。"
        a.alertStyle = .warning
        a.addButton(withTitle: "继续转换")
        a.addButton(withTitle: "退出")
        if a.runModal() == .alertSecondButtonReturn { return .terminateNow }
        return .terminateCancel
    }
}
