import AppKit
import LauncherCore
import SwiftUI

struct GameDetailView: View {
    @EnvironmentObject private var model: AppModel
    let game: GameEntry
    @State private var hero: NSImage?
    @State private var showsLog = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let hero {
                    // Drawn as an overlay so that the image's own size never widens the window.
                    Color.clear
                        .frame(height: 220)
                        .overlay {
                            Image(nsImage: hero)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                        .clipped()
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 28) {
                    header
                    if game.installState != .missing {
                        LaunchOptionsView(game: game)
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("MacGamer")
        .task { hero = await model.hero(for: game) }
        .sheet(isPresented: $showsLog) { LogView(game: game) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(game.name)
                .font(.largeTitle.bold())
                .textSelection(.enabled)
            HStack(spacing: 14) {
                primaryButton
                Text(caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Menu {
                    Button("Журнал запуска…") { showsLog = true }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .controlSize(.large)
                .fixedSize()
                .accessibilityLabel("Ещё")
                .help("Ещё")
            }
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if game.installState == .missing {
            Button("Открыть Steam") { model.openSteam() }
                .controlSize(.extraLarge)
                .disabled(model.isLaunching)
        } else {
            Button {
                model.play(game)
            } label: {
                HStack(spacing: 8) {
                    if model.isLaunching {
                        ProgressView().controlSize(.small)
                        Text("Запускаем…")
                    } else {
                        Image(systemName: "play.fill")
                        Text("Играть")
                    }
                }
                .frame(minWidth: 120)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .disabled(game.installState != .ready || game.steamAppId == nil || model.isLaunching)
        }
    }

    private var caption: String {
        if !model.message.isEmpty {
            return model.message
        }
        switch game.installState {
        case .ready:
            return ""
        case .installing:
            return "Steam ещё устанавливает игру"
        case .updating:
            return "Steam обновляет игру"
        case .missing:
            return "Игра не установлена. Установите её в Steam."
        }
    }
}

private struct LaunchOptionsView: View {
    private enum WindowOption: Hashable {
        case off
        case size(VirtualDesktopSize)
        case custom
    }

    private struct VirtualDesktopSize: Hashable {
        var width: Int
        var height: Int
    }

    private static let presets = [
        VirtualDesktopSize(width: 1280, height: 720),
        VirtualDesktopSize(width: 1600, height: 900),
        VirtualDesktopSize(width: 1920, height: 1080),
        VirtualDesktopSize(width: 2560, height: 1440)
    ]

    @EnvironmentObject private var model: AppModel
    let game: GameEntry
    @State private var editsCustomSize = false
    @State private var width = "1920"
    @State private var height = "1080"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Параметры запуска")
                .font(.headline)
            VStack(spacing: 0) {
                row("Графика", hint: model.effectiveBackend(for: game).hint) {
                    Picker("Графика", selection: backend) {
                        Text("По умолчанию (\(model.defaultBackend.title))").tag(GraphicsBackend?.none)
                        Divider()
                        ForEach(model.backendChoices(including: game.backend), id: \.self) {
                            Text($0.title).tag(GraphicsBackend?.some($0))
                        }
                    }
                }
                Divider()
                row("Играть в окне", hint: "Включите, если игра неправильно разворачивается на весь экран") {
                    Picker("Играть в окне", selection: window) {
                        Text("Выключено").tag(WindowOption.off)
                        Divider()
                        ForEach(Self.presets, id: \.self) {
                            Text("\(String($0.width)) × \(String($0.height))").tag(WindowOption.size($0))
                        }
                        Text("Свой размер").tag(WindowOption.custom)
                    }
                }
                if window.wrappedValue == .custom {
                    customSize
                }
                // DXMT and D3DMetal ignore this setting.
                if model.effectiveBackend(for: game) == .dxvk {
                    Divider()
                    row("Показывать FPS", hint: "Счётчик кадров поверх игры") {
                        Toggle("Показывать FPS", isOn: Binding(
                            get: { game.hud },
                            set: { model.setGameHud($0, for: game) }
                        ))
                        .toggleStyle(.switch)
                    }
                }
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .onAppear {
            if let desktop = game.virtualDesktop {
                width = String(desktop.width)
                height = String(desktop.height)
            }
        }
    }

    private func row(_ title: String, hint: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control()
                .labelsHidden()
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var customSize: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            TextField("Ширина", text: $width)
                .frame(width: 64)
            Text("×")
            TextField("Высота", text: $height)
                .frame(width: 64)
            Button("Применить", action: applyCustomSize)
        }
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.trailing)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var backend: Binding<GraphicsBackend?> {
        Binding(get: { game.backend }, set: { model.setGameBackend($0, for: game) })
    }

    private var window: Binding<WindowOption> {
        Binding(
            get: {
                if editsCustomSize { return .custom }
                guard let desktop = game.virtualDesktop else { return .off }
                let size = VirtualDesktopSize(width: desktop.width, height: desktop.height)
                return Self.presets.contains(size) ? .size(size) : .custom
            },
            set: { option in
                editsCustomSize = option == .custom
                switch option {
                case .off:
                    model.setGameDesktop(nil, for: game)
                case .size(let size):
                    model.setGameDesktop(VirtualDesktop(width: size.width, height: size.height), for: game)
                case .custom:
                    break
                }
            }
        )
    }

    private func applyCustomSize() {
        guard let width = Int(width), let height = Int(height) else {
            model.errorText = Diagnostics.explain(MacGamerError.invalidDesktopSize("\(width)x\(height)"))
            return
        }
        model.setGameDesktop(VirtualDesktop(width: width, height: height), for: game)
    }
}

private struct LogView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let game: GameEntry

    var body: some View {
        let url = model.latestLog(for: game)
        let text = url.flatMap { try? Diagnostics.summarizeLog(at: $0.path) }
        VStack(alignment: .leading, spacing: 14) {
            Text("Журнал запуска")
                .font(.title2.bold())
            if let text {
                ScrollView {
                    Text(text)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text("Эту игру ещё не запускали из MacGamer.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                if let url, let text {
                    Button("Скопировать") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Spacer()
                Button("Готово") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: 420)
    }
}

extension GraphicsBackend {
    var title: String {
        switch self {
        case .dxmt: "Metal"
        case .dxvk: "Vulkan"
        case .d3dmetal: "D3DMetal"
        case .wined3d: "Wine"
        }
    }

    var hint: String {
        switch self {
        case .dxmt: "Подходит большинству игр"
        case .dxvk: "Попробуйте, если с Metal игра не запускается или рисует с ошибками"
        case .d3dmetal: "Для игр на DirectX 12"
        case .wined3d: "Запасной вариант: совместимее, но медленнее"
        }
    }
}
