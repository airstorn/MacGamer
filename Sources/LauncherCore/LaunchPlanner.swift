import Foundation

public struct LaunchPlanner: Sendable {
    private let paths: AppPaths
    private let runtimeStore: RuntimeStore
    private let bottleStore: BottleStore
    private let libraryStore: LibraryStore

    public init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        self.runtimeStore = RuntimeStore(paths: paths)
        self.bottleStore = BottleStore(paths: paths, runtimeStore: runtimeStore)
        self.libraryStore = LibraryStore(paths: paths)
    }

    public func planManual(
        bottleId: String,
        exe: String,
        arguments: [String] = [],
        workdir: String? = nil,
        env: [String: String] = [:],
        backend: GraphicsBackend? = nil,
        hud: Bool? = nil,
        desktop: DesktopOverride = .inherit,
        gameId: String = "manual"
    ) throws -> LaunchCommand {
        let bottle = try bottleStore.load(id: bottleId)
        guard bottleStore.isHealthy(id: bottleId) else {
            throw MacGamerError.bottleBroken(bottleId)
        }
        let selected = backend ?? bottle.backend
        let virtualDesktop = try resolvedDesktop(desktop, saved: nil)
        return try makeCommand(
            bottle: bottle,
            windowsArgs: [exe] + arguments,
            workdir: workdir,
            extraEnv: env,
            backend: selected,
            hud: hud ?? false,
            virtualDesktop: virtualDesktop,
            desktopName: "mg-manual",
            gameId: gameId
        )
    }

    public func planSteamOpen(bottleId: String? = nil) throws -> LaunchCommand {
        let bottle = try resolveSteamBottle(id: bottleId)
        guard let steamPath = bottle.steamExePath else {
            throw MacGamerError.steamPathMissing
        }
        let backend = preferredGraphicsBackend(bottle.backend)
        if let installer = pendingInstaller(path: steamPath, bottle: bottle) {
            return try makeCommand(
                bottle: bottle,
                windowsArgs: [installer.path],
                workdir: installer.deletingLastPathComponent().path,
                extraEnv: [:],
                backend: backend,
                hud: false,
                virtualDesktop: nil,
                desktopName: "mg-steam",
                gameId: "steam-setup"
            )
        }
        let resolved = try resolveSteamExecutable(path: steamPath, bottle: bottle)
        let steamDir = URL(fileURLWithPath: resolved).deletingLastPathComponent()
        try SteamWebHelperFix.apply(steamDirectory: steamDir)
        return try makeCommand(
            bottle: bottle,
            windowsArgs: [resolved],
            workdir: steamDir.path,
            extraEnv: [:],
            backend: backend,
            hud: bottle.hud,
            virtualDesktop: nil,
            desktopName: "mg-steam",
            gameId: "steam-client"
        )
    }

    public func planSteamShutdown(bottleId: String? = nil) throws -> LaunchCommand {
        let bottle = try resolveSteamBottle(id: bottleId)
        guard let steamPath = bottle.steamExePath else {
            throw MacGamerError.steamPathMissing
        }
        let resolved = try resolveSteamExecutable(path: steamPath, bottle: bottle)
        return try makeCommand(
            bottle: bottle,
            windowsArgs: [resolved, "-shutdown"],
            workdir: URL(fileURLWithPath: resolved).deletingLastPathComponent().path,
            extraEnv: [:],
            backend: preferredGraphicsBackend(bottle.backend),
            hud: false,
            virtualDesktop: nil,
            desktopName: "mg-steam",
            gameId: "steam-shutdown"
        )
    }

    /// The chosen SteamSetup.exe while Steam itself is not in the bottle yet.
    private func pendingInstaller(path: String, bottle: BottleConfig) -> URL? {
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent.lowercased() == "steamsetup.exe",
              FileManager.default.fileExists(atPath: path),
              !SetupGuide.isSteamInstalled(bottle, paths: paths) else {
            return nil
        }
        return url
    }

    public func planSteamLaunch(
        appId: Int,
        bottleId: String? = nil,
        backend: GraphicsBackend? = nil,
        useBottleBackend: Bool = false,
        hud: Bool? = nil,
        desktop: DesktopOverride = .inherit
    ) throws -> LaunchCommand {
        let bottle = try resolveSteamBottle(id: bottleId)
        guard let steamPath = bottle.steamExePath else {
            throw MacGamerError.steamPathMissing
        }
        let resolved = try resolveSteamExecutable(path: steamPath, bottle: bottle)
        let steamDir = URL(fileURLWithPath: resolved).deletingLastPathComponent()
        try SteamWebHelperFix.apply(steamDirectory: steamDir)
        let game = gameEntry(appId: appId, bottleId: bottle.id)
        let selectedBackend: GraphicsBackend
        if useBottleBackend {
            selectedBackend = preferredGraphicsBackend(bottle.backend)
        } else if let backend {
            selectedBackend = backend
        } else if let gameBackend = game?.backend {
            selectedBackend = gameBackend
        } else {
            selectedBackend = preferredGraphicsBackend(bottle.backend)
        }
        let virtualDesktop = try resolvedDesktop(desktop, saved: game?.virtualDesktop)
        return try makeCommand(
            bottle: bottle,
            windowsArgs: [resolved, "-applaunch", "\(appId)"],
            workdir: steamDir.path,
            extraEnv: [:],
            backend: selectedBackend,
            hud: hud ?? game?.hud ?? false,
            virtualDesktop: virtualDesktop,
            desktopName: "mg-\(appId)",
            gameId: "steam-\(appId)"
        )
    }

    private func preferredGraphicsBackend(_ configured: GraphicsBackend) -> GraphicsBackend {
        if configured == .wined3d {
            return .dxmt
        }
        return configured
    }

    public func describe(_ command: LaunchCommand) -> String {
        let interesting = command.environment.keys.sorted().filter { key in
            key.hasPrefix("WINE") || key.hasPrefix("DXMT") || key.hasPrefix("DXVK")
                || key.hasPrefix("CX_") || key == "ROSETTA_ADVERTISE_AVX"
        }
        var lines = [
            "backend: \(command.backend.rawValue)",
            "prefix: \(command.winePrefix)",
            "log: \(command.logPath)",
            "desktop: \(command.virtualDesktop?.spec ?? "off")",
            "cmd: /usr/bin/arch -x86_64 \(command.executable) \(command.arguments.joined(separator: " "))"
        ]
        if let cwd = command.workingDirectory {
            lines.insert("cwd: \(cwd)", at: 2)
        }
        lines.append("env:")
        lines.append(contentsOf: interesting.map { "  \($0)=\(command.environment[$0] ?? "")" })
        return lines.joined(separator: "\n")
    }

    private func resolveSteamBottle(id: String?) throws -> BottleConfig {
        if let id {
            return try bottleStore.load(id: id)
        }
        guard let bottle = try bottleStore.steamBottle() else {
            throw MacGamerError.bottleNotFound("steam")
        }
        return bottle
    }

    private func resolveSteamExecutable(path: String, bottle: BottleConfig) throws -> String {
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent.lowercased()
        if name == "steam.exe" {
            guard FileManager.default.fileExists(atPath: path) else {
                throw MacGamerError.steamPathInvalid(path)
            }
            return path
        }
        if name == "steamsetup.exe" {
            let prefixSteam = paths.installedSteam(bottleId: bottle.id)
            if FileManager.default.fileExists(atPath: prefixSteam.path) {
                return prefixSteam.path
            }
            throw MacGamerError.steamPathInvalid(
                "Steam ещё не установлен. Откройте Steam, чтобы запустить установщик"
            )
        }
        throw MacGamerError.steamPathInvalid(path)
    }

    private func gameEntry(appId: Int, bottleId: String) -> GameEntry? {
        let games = (try? libraryStore.load().games) ?? []
        return games.first { $0.steamAppId == appId && $0.bottleId == bottleId }
    }

    private func resolvedDesktop(_ override: DesktopOverride, saved: VirtualDesktop?) throws -> VirtualDesktop? {
        switch override {
        case .inherit:
            if let saved {
                try saved.validate()
            }
            return saved
        case .disabled:
            return nil
        case .enabled(let desktop):
            try desktop.validate()
            return desktop
        }
    }

    private func makeCommand(
        bottle: BottleConfig,
        windowsArgs: [String],
        workdir: String?,
        extraEnv: [String: String],
        backend: GraphicsBackend,
        hud: Bool,
        virtualDesktop: VirtualDesktop?,
        desktopName: String,
        gameId: String
    ) throws -> LaunchCommand {
        let report = Doctor(paths: paths).report()
        if report.chip == "arm64" && !report.rosettaInstalled {
            throw MacGamerError.rosettaMissing
        }
        let info = try runtimeStore.installedInfo()
        let overlay = try runtimeStore.overlayURL(for: backend)
        if backend == .dxmt, let overlay {
            try runtimeStore.deployDxmtDLLs(overlayRoot: overlay, bottleId: bottle.id)
        }
        let backendEnv = try BackendOverlay.environment(
            backend: backend,
            overlayURL: overlay,
            hud: hud,
            gptkCapable: info.gptkCapable,
            gptkImported: report.gptkImported
        )
        let runtimeRoot = try runtimeStore.variantRoot(for: backend)
        let wineBinary = try runtimeStore.wine64URL(variant: runtimeRoot)

        let logDir = paths.logDirectory(gameId: gameId)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let logPath = logDir.appendingPathComponent("\(stamp).log").path

        var environment: [String: String] = [
            "WINEPREFIX": paths.bottlePrefix(id: bottle.id).path,
            "WINEDEBUG": "-all",
            "WINEDLLOVERRIDES": backendEnv.overrides,
            "CX_ROOT": runtimeRoot.path,
            SteamSession.profileVariable: SteamSession.profile(
                backend: backend,
                hud: hud,
                desktop: virtualDesktop
            )
        ]
        let server = wineBinary.deletingLastPathComponent().appendingPathComponent("wineserver")
        if FileManager.default.isExecutableFile(atPath: server.path) {
            environment["WINESERVER"] = server.path
        }
        environment["WINELOADER"] = wineBinary.path
        environment.merge(WineSync.environment(prefix: paths.bottlePrefix(id: bottle.id))) { _, new in new }
        let runtimeLib = runtimeRoot.appendingPathComponent("lib", isDirectory: true)
        let runtimeLib64 = runtimeRoot.appendingPathComponent("lib64", isDirectory: true)
        var fallbackParts: [String] = []
        if FileManager.default.fileExists(atPath: runtimeLib64.path) { fallbackParts.append(runtimeLib64.path) }
        if FileManager.default.fileExists(atPath: runtimeLib.path) { fallbackParts.append(runtimeLib.path) }
        fallbackParts.append("/usr/local/lib")
        if let existing = ProcessInfo.processInfo.environment["DYLD_FALLBACK_LIBRARY_PATH"], !existing.isEmpty {
            fallbackParts.append(existing)
        }
        if !fallbackParts.isEmpty {
            environment["DYLD_FALLBACK_LIBRARY_PATH"] = fallbackParts.joined(separator: ":")
        }
        let caCandidates = [
            "/usr/local/etc/ca-certificates/cert.pem",
            "/usr/local/etc/openssl@3/cert.pem",
            "/etc/ssl/cert.pem"
        ]
        if let ca = caCandidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            environment["SSL_CERT_FILE"] = ca
            environment["CURL_CA_BUNDLE"] = ca
        }
        if let wineDll = runtimeStore.wineDllPath(root: runtimeRoot) {
            let prepend = backendEnv.dllPathPrepend.map { "\($0):" } ?? ""
            environment["WINEDLLPATH"] = prepend + wineDll
        } else if let prepend = backendEnv.dllPathPrepend {
            environment["WINEDLLPATH_PREPEND"] = prepend
        }
        for (key, value) in backendEnv.extra {
            environment[key] = value
        }
        for (key, value) in extraEnv {
            environment[key] = value
        }

        var arguments = windowsArgs
        if let virtualDesktop {
            try virtualDesktop.validate()
            arguments = [
                "explorer",
                "/desktop=\(desktopName),\(virtualDesktop.spec)"
            ] + windowsArgs
        }

        return LaunchCommand(
            executable: wineBinary.path,
            arguments: arguments,
            environment: environment,
            workingDirectory: workdir,
            backend: backend,
            winePrefix: paths.bottlePrefix(id: bottle.id).path,
            logPath: logPath,
            virtualDesktop: virtualDesktop
        )
    }
}
