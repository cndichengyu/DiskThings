import AppKit
import SwiftUI

#if !DISKTHINGS_TEST
@main
struct DiskThingsApp: App {
    static let mainWindowID = "main"
    static let showMenuBarKey = "showMenuBarExtra"

    @StateObject private var store = DriveStore()
    @AppStorage(showMenuBarKey) private var showMenuBarExtra = true

    var body: some Scene {
        Window("DiskThings", id: Self.mainWindowID) {
            ContentView(store: store)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(after: .newItem) {
                Button("刷新磁盘信息") { store.refresh() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("推出全部外置硬盘") { store.ejectAll() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(store.operationDriveID != nil || store.drives.isEmpty)
            }
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarContent(store: store)
        } label: {
            Image(systemName: (store.worstHealth ?? .good) >= .warning ? "externaldrive.badge.exclamationmark" : "externaldrive")
        }

        Settings {
            SettingsView()
        }
    }
}
#else
enum DiskThingsApp {
    static let mainWindowID = "main"
    static let showMenuBarKey = "showMenuBarExtra"
}
#endif
