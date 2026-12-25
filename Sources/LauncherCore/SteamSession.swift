import Darwin
import Foundation

struct WineProcess: Equatable {
    var arguments: [String]
    var environment: [String: String]

    /// The Windows program. Wine removes its loader from the arguments, but only once the process has started up.
    var program: String {
        arguments.first { !["wine", "wine64", "wineloader"].contains(Self.name(of: $0)) } ?? ""
    }

    var isSteam: Bool { Self.name(of: program) == "steam.exe" }

    private static func name(of path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map { $0.lowercased() } ?? ""
    }

    var isSteamGame: Bool {
        program.replacingOccurrences(of: "\\", with: "/").lowercased().contains("/steamapps/common/")
    }

    static func running(prefix: URL) -> [WineProcess] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0, let process = read(pid: pid),
                  process.environment["WINEPREFIX"] == prefix.path else { return nil }
            return process
        }
    }

    private static func read(pid: pid_t) -> WineProcess? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        return parse(buffer.prefix(size))
    }

    /// Layout: argc, executable path, zero padding, arguments, environment.
    static func parse(_ buffer: ArraySlice<UInt8>) -> WineProcess? {
        guard buffer.count > 4 else { return nil }
        let count = Int(buffer.prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        let strings = buffer.dropFirst(4)
            .split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
            .dropFirst()
        guard strings.count >= count else { return nil }
        var environment: [String: String] = [:]
        for entry in strings.dropFirst(count) {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            environment[String(entry[..<separator])] = String(entry[entry.index(after: separator)...])
        }
        return WineProcess(arguments: Array(strings.prefix(count)), environment: environment)
    }
}

/// A running Steam starts games with its own environment, so new launch settings need a Steam restart.
public struct SteamSession: Sendable {
    public enum State: Equatable, Sendable {
        /// Steam is closed or already uses the requested settings.
        case ready
        case needsRestart
        /// Settings differ, but closing Steam would also close a running game.
        case gameRunning
    }

    static let profileVariable = "MACGAMER_PROFILE"

    private let planner: LaunchPlanner
    private let launcher: ProcessLauncher

    public init(planner: LaunchPlanner, launcher: ProcessLauncher = ProcessLauncher()) {
        self.planner = planner
        self.launcher = launcher
    }

    static func profile(backend: GraphicsBackend, hud: Bool, desktop: VirtualDesktop?) -> String {
        "backend=\(backend.rawValue) hud=\(hud) desktop=\(desktop?.spec ?? "off")"
    }

    public func state(for command: LaunchCommand) -> State {
        Self.state(
            processes: WineProcess.running(prefix: URL(fileURLWithPath: command.winePrefix)),
            profile: command.environment[Self.profileVariable]
        )
    }

    static func state(processes: [WineProcess], profile: String?) -> State {
        guard let steam = processes.first(where: \.isSteam),
              steam.environment[profileVariable] != profile else { return .ready }
        return processes.contains(where: \.isSteamGame) ? .gameRunning : .needsRestart
    }

    /// Asks Steam to quit and waits for it. Blocks, so call it off the main thread.
    public func shutdown(bottleId: String? = nil, timeout: TimeInterval = 60) throws {
        let command = try planner.planSteamShutdown(bottleId: bottleId)
        let prefix = URL(fileURLWithPath: command.winePrefix)
        guard !WineProcess.running(prefix: prefix).contains(where: \.isSteamGame) else {
            throw MacGamerError.steamGameRunning
        }
        _ = try launcher.run(command, wait: false)
        guard wait(timeout, until: { !WineProcess.running(prefix: prefix).contains(where: \.isSteam) }) else {
            throw MacGamerError.steamShutdownTimedOut
        }
        // A wineserver that outlives Steam would keep its old sync mode; launching still works if it does.
        _ = wait(15, until: { WineSync.serverState(prefix: prefix) == .stopped })
    }

    private func wait(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return true
    }
}
