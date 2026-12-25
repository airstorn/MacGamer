import Foundation

/// Wine always loads builtin DLLs from its own lib directory before WINEDLLPATH, so a graphics backend
/// only takes effect when its DLLs are in that directory. Each backend gets its own clone of the runtime.
struct RuntimeVariants {
    static let layoutVersion = 1
    static let overlaidDLLs = ["d3d11.dll", "dxgi.dll", "d3d10core.dll"]
    private static let stampName = "variant-stamp"
    private static let excluded: Set<String> = ["overlays", "variants", "runtime-info.json"]

    let runtimeRoot: URL
    /// Path of the Wine binary relative to the runtime root, for example `bin/wine64`.
    let wineBinary: String
    let dxmtOverlay: URL?
    let archive: URL?

    private var fm: FileManager { .default }

    private func wineLib(in root: URL) -> URL {
        root.appendingPathComponent(wineBinary)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("lib/wine", isDirectory: true)
    }

    func prepare(backend: GraphicsBackend, overlay: URL?) throws -> URL {
        let variants = runtimeRoot.appendingPathComponent("variants", isDirectory: true)
        let destination = variants.appendingPathComponent(backend.rawValue, isDirectory: true)
        let stamp = stamp(overlay: overlay)
        let current = try? String(contentsOf: destination.appendingPathComponent(Self.stampName), encoding: .utf8)
        if current == stamp {
            return destination
        }

        try fm.createDirectory(at: variants, withIntermediateDirectories: true)
        let staging = variants.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        for name in try fm.contentsOfDirectory(atPath: runtimeRoot.path) where !Self.excluded.contains(name) {
            try fm.copyItem(
                at: runtimeRoot.appendingPathComponent(name),
                to: staging.appendingPathComponent(name)
            )
        }
        let lib = wineLib(in: staging)
        if fm.fileExists(atPath: lib.path) {
            if backend != .dxmt, isMergedWithDxmt() {
                try restoreOriginals(into: lib)
            }
            if let overlay {
                try apply(overlay: overlay, backend: backend, to: lib)
            }
        }
        try stamp.write(to: staging.appendingPathComponent(Self.stampName), atomically: true, encoding: .utf8)
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: staging, to: destination)
        return destination
    }

    private func apply(overlay: URL, backend: GraphicsBackend, to lib: URL) throws {
        let dlls = backend == .d3dmetal ? overlay.appendingPathComponent("wine", isDirectory: true) : overlay
        for name in ["x86_64-windows", "i386-windows", "x86_64-unix"] {
            try copyContents(
                of: dlls.appendingPathComponent(name, isDirectory: true),
                to: lib.appendingPathComponent(name, isDirectory: true)
            )
        }
        if backend == .d3dmetal {
            try copyContents(
                of: overlay.appendingPathComponent("external", isDirectory: true),
                to: lib.deletingLastPathComponent().appendingPathComponent("external", isDirectory: true)
            )
        }
    }

    private func copyContents(of source: URL, to destination: URL) throws {
        guard fm.fileExists(atPath: source.path) else { return }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: source.path) {
            let target = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: source.appendingPathComponent(name), to: target)
        }
    }

    /// Runtimes installed by earlier versions had DXMT copied over Wine's own Direct3D DLLs.
    private func isMergedWithDxmt() -> Bool {
        guard let dxmtOverlay else { return false }
        let name = "x86_64-windows/d3d11.dll"
        let overlay = dxmtOverlay.appendingPathComponent(name)
        return fm.fileExists(atPath: overlay.path)
            && fm.contentsEqual(atPath: wineLib(in: runtimeRoot).appendingPathComponent(name).path, andPath: overlay.path)
    }

    private func restoreOriginals(into lib: URL) throws {
        guard let archive else { throw MacGamerError.bundledRuntimeMissing }
        let folders = ["x86_64-windows", "i386-windows"]
        let extracted = lib.appendingPathComponent(".originals", isDirectory: true)
        defer { try? fm.removeItem(at: extracted) }
        try RuntimeStore.extract(
            archive: archive,
            to: extracted,
            members: folders.flatMap { folder in Self.overlaidDLLs.map { "*lib/wine/\(folder)/\($0)" } }
        )
        guard let root = RuntimeStore.wineLibrary(under: extracted) else {
            throw MacGamerError.bundledRuntimeMissing
        }
        for folder in folders {
            try copyContents(
                of: root.appendingPathComponent(folder, isDirectory: true),
                to: lib.appendingPathComponent(folder, isDirectory: true)
            )
        }
    }

    /// Rebuilds a variant after the base runtime, an overlay or the imported GPTK changes.
    private func stamp(overlay: URL?) -> String {
        let unix = wineLib(in: runtimeRoot).appendingPathComponent("x86_64-unix", isDirectory: true)
        var parts = ["layout \(Self.layoutVersion)"]
        parts += signature(of: unix)
        if let overlay {
            for name in ["x86_64-windows", "wine/x86_64-windows", "external"] {
                parts += signature(of: overlay.appendingPathComponent(name, isDirectory: true))
            }
        }
        return parts.joined(separator: "\n")
    }

    private func signature(of directory: URL) -> [String] {
        let names = ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        return names.map { name in
            let attributes = try? fm.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(directory.lastPathComponent)/\(name) \(attributes?[.size] ?? 0) \(modified)"
        }
    }
}
