import Foundation

enum Resources {
    /// Prefers the copy inside MacGamer.app: `Bundle.module` only looks next to the app
    /// and in this checkout's .build directory, and crashes when neither exists.
    static let bundle: Bundle = locate(in: [
        Bundle.main.resourceURL,
        Bundle.main.bundleURL,
        Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
    ]) ?? .module

    static func locate(in directories: [URL?]) -> Bundle? {
        for directory in directories.compactMap({ $0 }) {
            let url = directory.appendingPathComponent("MacGamer_LauncherCore.bundle", isDirectory: true)
            if let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return nil
    }
}
