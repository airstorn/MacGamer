import AppKit
import SwiftUI

@main
struct MacGamerApp: App {
    @StateObject private var model = AppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("MacGamer", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 520)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 960, height: 660)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Steam") {
                Button("Открыть Steam") { model.openSteam() }
                    .keyboardShortcut("s", modifiers: [.command])
                    .disabled(model.setupStatus.step != .ready || model.isLaunching)
                Button("Обновить библиотеку") { model.syncSteam() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(model.setupStatus.step != .ready)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.setupStatus.step == .ready {
            ContentView()
        } else {
            SetupWizardView()
        }
    }
}
