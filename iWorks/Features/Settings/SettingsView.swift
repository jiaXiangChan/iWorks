import SwiftUI

/// 设置窗口（⌘,）。按《功能规格 2.12》分栏，目前先落地「通用 / 库」两栏。
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("通用", systemImage: "gearshape") }
            LibrarySettingsView()
                .tabItem { Label("库", systemImage: "folder") }
        }
        .frame(width: 640, height: 480)
    }
}
