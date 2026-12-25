import AppKit
import Foundation
import ImageIO
import LauncherCore
import SwiftUI
import UniformTypeIdentifiers

enum SteamAction: Sendable {
    /// Ask before restarting a Steam that uses other launch settings.
    case check
    case restart
    /// Launch through the running Steam as it is.
    case keep
}

private enum LaunchOutcome: Sendable {
    case launched(LaunchCommand)
    case needsRestart
}

@MainActor
final class AppModel: ObservableObject {
    private static let selectionKey = "selectedGame"
    /// Steam lists its shared redistributables as an app, but nobody plays them.
    private static let hiddenApps: Set<Int> = [228980]

    @Published var games: [GameEntry] = []
    @Published var bottles: [BottleConfig] = []
    @Published var message: String = ""
    @Published var errorText: String = ""
    @Published var selectedGameId: String? {
        didSet { UserDefaults.standard.set(selectedGameId, forKey: Self.selectionKey) }
    }
    @Published var setupStatus = SetupStatus(step: .runtime, title: "", detail: "")
    @Published var serviceStatuses: [ServiceStatus] = []
    @Published var isBusy = false
    @Published var isLaunching = false
    @Published var restartRequest: GameEntry?
    @Published var progressText = ""
    @Published var iconEpoch = 0

    let paths: AppPaths
    private var iconImages: [Int: NSImage] = [:]
    private var iconMisses = Set<Int>()
    private var iconTasks: [Int: Task<Data?, Never>] = [:]
    private var messageTask: Task<Void, Never>?
    private let libraryStore: LibraryStore
    private let bottleStore: BottleStore
    private let steamLibrary: SteamLibrary
    private let planner: LaunchPlanner

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        libraryStore = LibraryStore(paths: paths)
        bottleStore = BottleStore(paths: paths)
        steamLibrary = SteamLibrary(paths: paths)
        planner = LaunchPlanner(paths: paths)
        selectedGameId = UserDefaults.standard.string(forKey: Self.selectionKey)
        refresh()
        startWatching()
    }

    var installedGames: [GameEntry] { games.filter { $0.installState != .missing } }
    var missingGames: [GameEntry] { games.filter { $0.installState == .missing } }
    var steamBottle: BottleConfig? { bottles.first { $0.role == .steam } }
    var isGPTKImported: Bool { serviceStatuses.contains { $0.id == "d3dmetal" && $0.health == .ok } }

    func refresh() {
        let report = Doctor(paths: paths).report()
        bottles = (try? bottleStore.list()) ?? []
        games = ((try? libraryStore.load().games) ?? [])
            .filter { !Self.hiddenApps.contains($0.steamAppId ?? 0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        setupStatus = SetupGuide.status(doctor: report, bottles: bottles, paths: paths)
        serviceStatuses = SetupGuide.services(doctor: report, bottles: bottles, paths: paths)
        if selectedGame == nil {
            selectedGameId = (installedGames.first ?? missingGames.first)?.id
        }
    }

    func chooseSteamFile() {
        let panel = NSOpenPanel()
        panel.message = "Выберите SteamSetup.exe или steam.exe"
        panel.prompt = "Выбрать"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        if let exe = UTType(filenameExtension: "exe") {
            panel.allowedContentTypes = [exe]
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        useSteam(at: url.path)
    }

    /// The first call creates the bottle, which takes Wine about half a minute.
    func useSteam(at path: String) {
        guard !isBusy else { return }
        isBusy = true
        progressText = "Подготовка Windows-окружения…"
        errorText = ""
        let library = steamLibrary
        Task {
            do {
                _ = try await Task.detached { try library.use(path: path) }.value
                finishBusy()
                startWatching()
                if setupStatus.step == .steam {
                    openSteam()
                }
            } catch {
                finishBusy()
                errorText = Diagnostics.explain(error)
            }
        }
    }

    private func finishBusy() {
        isBusy = false
        progressText = ""
        refresh()
    }

    /// Shows a short confirmation that disappears on its own.
    private func show(_ text: String) {
        messageTask?.cancel()
        message = text
        messageTask = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled {
                message = ""
            }
        }
    }

    func installRosetta() {
        guard !isBusy else { return }
        isBusy = true
        progressText = "Установка Rosetta…"
        errorText = ""
        Task {
            do {
                try await Task.detached {
                    try RosettaInstaller.install()
                }.value
                finishBusy()
            } catch {
                finishBusy()
                errorText = Diagnostics.explain(error)
            }
        }
    }

    func installRuntime() {
        guard !isBusy else { return }
        isBusy = true
        progressText = "Установка Wine…"
        errorText = ""
        let paths = self.paths
        Task {
            do {
                try await Self.runInstall(paths: paths) { text in
                    await self.updateProgress(text)
                }
                finishBusy()
            } catch {
                finishBusy()
                errorText = Diagnostics.explain(error)
            }
        }
    }

    func openSteam() {
        let installing = setupStatus.step == .steam
        launch(installing ? "Установщик откроется через несколько секунд" : "Steam откроется через несколько секунд") {
            try $0.planSteamOpen()
        }
    }

    func syncSteam() {
        do {
            _ = try steamLibrary.sync()
            iconImages.removeAll()
            iconMisses.removeAll()
            iconEpoch += 1
            errorText = ""
            refresh()
            show("Библиотека обновлена")
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    func icon(for game: GameEntry) async -> NSImage? {
        guard let appId = game.steamAppId else {
            return nil
        }
        if let image = iconImages[appId] {
            return image
        }
        if iconMisses.contains(appId) {
            return nil
        }
        let data: Data?
        if let inflight = iconTasks[appId] {
            data = await inflight.value
        } else {
            let roots = steamRoots(for: game)
            let paths = self.paths
            let task = Task.detached {
                await GameIcons.load(appId: appId, steamRoots: roots, paths: paths)
            }
            iconTasks[appId] = task
            data = await task.value
            iconTasks[appId] = nil
        }
        guard let data, let image = thumbnail(from: data) else {
            if iconImages[appId] == nil {
                iconMisses.insert(appId)
            }
            return iconImages[appId]
        }
        iconImages[appId] = image
        iconMisses.remove(appId)
        return image
    }

    func play(_ game: GameEntry, steam: SteamAction = .check) {
        guard let appId = game.steamAppId else {
            errorText = "У игры нет steamAppId"
            return
        }
        let bottleId = game.bottleId
        launch("Окно игры откроется через несколько секунд", steam: steam, game: game) { planner in
            try planner.planSteamLaunch(appId: appId, bottleId: bottleId)
        }
    }

    /// Preparing a runtime clone and restarting Steam both block, so neither runs on the main thread.
    private func launch(
        _ text: String,
        steam: SteamAction = .keep,
        game: GameEntry? = nil,
        plan: @escaping @Sendable (LaunchPlanner) throws -> LaunchCommand
    ) {
        guard !isLaunching else { return }
        isLaunching = true
        errorText = ""
        messageTask?.cancel()
        message = steam == .restart ? "Перезапускаем Steam…" : ""
        let planner = self.planner
        Task {
            defer { isLaunching = false }
            do {
                let outcome = try await Task.detached {
                    try Self.run(planner: planner, steam: steam, plan: plan)
                }.value
                switch outcome {
                case .launched(let command):
                    show(launchMessage(text, command: command))
                case .needsRestart:
                    restartRequest = game
                }
            } catch {
                message = ""
                errorText = Diagnostics.explain(error)
            }
        }
    }

    nonisolated private static func run(
        planner: LaunchPlanner,
        steam: SteamAction,
        plan: (LaunchPlanner) throws -> LaunchCommand
    ) throws -> LaunchOutcome {
        var command = try plan(planner)
        let session = SteamSession(planner: planner)
        if steam != .keep {
            switch session.state(for: command) {
            case .ready:
                break
            case .gameRunning:
                throw MacGamerError.steamGameRunning
            case .needsRestart:
                guard steam == .restart else { return .needsRestart }
                try session.shutdown()
                command = try plan(planner)
            }
        }
        _ = try ProcessLauncher().run(command, wait: false)
        return .launched(command)
    }

    private func launchMessage(_ text: String, command: LaunchCommand) -> String {
        guard command.environment[WineSync.variable] == "0" else { return text }
        return text + ". Чтобы игры меньше тормозили, полностью закройте Steam и откройте его снова"
    }

    func setBackend(_ backend: GraphicsBackend) {
        guard let steam = bottles.first(where: { $0.role == .steam }) else {
            errorText = "Сначала укажите Steam"
            return
        }
        do {
            try bottleStore.setBackend(id: steam.id, backend: backend)
            errorText = ""
            refresh()
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    var selectedGame: GameEntry? {
        games.first(where: { $0.id == selectedGameId })
    }

    func effectiveBackend(for game: GameEntry) -> GraphicsBackend {
        if let backend = game.backend {
            return backend
        }
        return defaultBackend
    }

    /// The planner never opens Steam itself with WineD3D, so that choice falls back to DXMT here too.
    var defaultBackend: GraphicsBackend {
        let backend = steamBottle?.backend ?? .dxmt
        return backend == .wined3d ? .dxmt : backend
    }

    func backendChoices(including current: GraphicsBackend?) -> [GraphicsBackend] {
        GraphicsBackend.allCases.filter { $0 != .d3dmetal || isGPTKImported || $0 == current }
    }

    func setGameBackend(_ backend: GraphicsBackend?, for game: GameEntry) {
        do {
            _ = try libraryStore.updateLaunchSettings(
                id: game.id,
                backend: backend,
                resetBackend: backend == nil
            )
            errorText = ""
            refresh()
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    func setGameHud(_ hud: Bool, for game: GameEntry) {
        do {
            _ = try libraryStore.updateLaunchSettings(id: game.id, hud: hud)
            errorText = ""
            refresh()
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    func setGameDesktop(_ desktop: VirtualDesktop?, for game: GameEntry) {
        do {
            _ = try libraryStore.updateLaunchSettings(
                id: game.id,
                virtualDesktop: desktop,
                resetDesktop: desktop == nil
            )
            errorText = ""
            refresh()
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    func latestLog(for game: GameEntry) -> URL? {
        let dir = paths.logDirectory(gameId: game.source == .steam
            ? "steam-\(game.steamAppId ?? 0)"
            : game.id)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        // Log names start with an ISO 8601 date, so the last name is the newest log.
        return files.filter { $0.pathExtension == "log" }.max { $0.lastPathComponent < $1.lastPathComponent }
    }

    func hero(for game: GameEntry) async -> NSImage? {
        guard let appId = game.steamAppId else { return nil }
        let roots = steamRoots(for: game)
        let data = await Task.detached {
            GameIcons.hero(appId: appId, steamRoots: roots).flatMap { try? Data(contentsOf: $0) }
        }.value
        return data.flatMap(NSImage.init(data:))
    }

    private func steamRoots(for game: GameEntry) -> [URL] {
        let bottle = bottles.first(where: { $0.id == game.bottleId })
            ?? bottles.first(where: { $0.role == .steam })
        guard let bottle else {
            return []
        }
        return GameIcons.clientRoots(bottle: bottle, paths: paths)
    }

    private func thumbnail(from data: Data) -> NSImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 160
            ] as CFDictionary
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                let size = NSSize(width: cgImage.width, height: cgImage.height)
                return NSImage(cgImage: cgImage, size: size)
            }
        }
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        return image
    }

    private func startWatching() {
        steamLibrary.stopWatching()
        do {
            try steamLibrary.startWatching(onChange: { [weak self] in
                Task { @MainActor in
                    self?.refresh()
                }
            })
        } catch let error as MacGamerError {
            switch error {
            case .steamPathMissing, .bottleNotFound:
                break
            default:
                errorText = Diagnostics.explain(error)
            }
        } catch {
            errorText = Diagnostics.explain(error)
        }
    }

    private func updateProgress(_ text: String) {
        progressText = text
    }

    nonisolated private static func runInstall(
        paths: AppPaths,
        onProgress: @escaping @Sendable (String) async -> Void
    ) async throws {
        try await RuntimeStore(paths: paths).install { message in
            let text = friendlyProgress(message)
            Task {
                await onProgress(text)
            }
        }
    }

    nonisolated private static func friendlyProgress(_ message: String) -> String {
        if message.contains("download dxmt") {
            return "Загрузка Metal (DXMT)…"
        }
        if message.contains("download dxvk") {
            return "Загрузка Vulkan (DXVK)…"
        }
        if message.contains("extracted dxmt") {
            return "Распаковка Metal (DXMT)…"
        }
        if message.contains("extracted dxvk") {
            return "Распаковка Vulkan (DXVK)…"
        }
        if message.contains("merged dxmt") {
            return "Подключение графики…"
        }
        if message.contains("extracted wine") || message.contains("wine from") {
            return "Распаковка Wine…"
        }
        if message.contains("runtime installed") {
            return "Среда запуска установлена"
        }
        if message.contains("already installed") {
            return "Среда запуска уже установлена"
        }
        return message
    }
}
