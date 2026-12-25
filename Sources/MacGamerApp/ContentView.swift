import LauncherCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !model.errorText.isEmpty {
                        ErrorBanner(text: model.errorText) { model.errorText = "" }
                    }
                }
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Открыть Steam") { model.openSteam() }
                            .disabled(model.isLaunching)
                            .help("Магазин, установка игр и друзья")
                        SettingsLink {
                            Label("Настройки", systemImage: "gearshape")
                        }
                        .help("Настройки MacGamer")
                    }
                }
        }
        .alert(
            "Перезапустить Steam?",
            isPresented: Binding(
                get: { model.restartRequest != nil },
                set: { if !$0 { model.restartRequest = nil } }
            ),
            presenting: model.restartRequest
        ) { game in
            Button("Перезапустить и играть") { model.play(game, steam: .restart) }
            Button("Играть без перезапуска") { model.play(game, steam: .keep) }
            Button("Отмена", role: .cancel) {}
        } message: { game in
            Text("Steam открыт с другими параметрами. Параметры «\(game.name)» применятся только после перезапуска.")
        }
    }

    private var sidebar: some View {
        List(selection: $model.selectedGameId) {
            if !model.installedGames.isEmpty {
                Section("Игры") {
                    ForEach(model.installedGames) { GameRow(game: $0).tag($0.id) }
                }
            }
            if !model.missingGames.isEmpty {
                Section("Не установлены") {
                    ForEach(model.missingGames) { GameRow(game: $0).tag($0.id) }
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let game = model.selectedGame {
            GameDetailView(game: game)
                .id(game.id)
        } else {
            ContentUnavailableView {
                Label("Пока нет игр", systemImage: "gamecontroller")
            } description: {
                Text("Установите игру в Steam, и она сама появится здесь.")
            } actions: {
                Button("Открыть Steam") { model.openSteam() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isLaunching)
                if !model.message.isEmpty {
                    Text(model.message)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("MacGamer")
        }
    }
}

private struct GameRow: View {
    let game: GameEntry

    var body: some View {
        HStack(spacing: 10) {
            GameIconView(game: game)
            VStack(alignment: .leading, spacing: 1) {
                Text(game.name)
                    .lineLimit(1)
                if game.installState == .installing || game.installState == .updating {
                    Text(game.installState.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(game.installState == .missing ? 0.6 : 1)
        .padding(.vertical, 3)
        .help(game.name)
    }
}

private struct GameIconView: View {
    @EnvironmentObject private var model: AppModel
    let game: GameEntry
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
        .task(id: "\(game.steamAppId ?? 0)-\(model.iconEpoch)") {
            image = await model.icon(for: game)
        }
    }
}

struct ErrorBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .textSelection(.enabled)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Закрыть сообщение")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}
