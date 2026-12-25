import Darwin
import Foundation

// Declared in <servers/bootstrap.h>, which the Darwin module does not export.
@_silgen_name("bootstrap_look_up")
private func bootstrapLookUp(
    _ bootstrap: mach_port_t,
    _ name: UnsafePointer<CChar>,
    _ port: UnsafeMutablePointer<mach_port_t>
) -> kern_return_t

/// Chooses between msync (thread sync through shared memory) and wineserver round trips.
///
/// Every process in a prefix must agree with its wineserver: a mismatch makes Wine exit with code 1.
public enum WineSync {
    public enum ServerState: Equatable, Sendable {
        case stopped
        case running(msync: Bool)
    }

    public static let variable = "WINEMSYNC"

    public static func environment(prefix: URL) -> [String: String] {
        environment(server: serverState(prefix: prefix))
    }

    public static func environment(server: ServerState) -> [String: String] {
        [variable: server == .running(msync: false) ? "0" : "1"]
    }

    public static func serverState(prefix: URL) -> ServerState {
        var info = stat()
        guard stat(prefix.path, &info) == 0 else { return .stopped }
        let device = String(UInt64(truncatingIfNeeded: info.st_dev), radix: 16)
        let inode = String(info.st_ino, radix: 16)
        let lock = "/tmp/.wine-\(getuid())/server-\(device)-\(inode)/lock"
        guard isLocked(path: lock) else { return .stopped }
        return .running(msync: isPortRegistered("wine-\(inode)-msync"))
    }

    static func isLocked(path: String) -> Bool {
        let descriptor = open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = 0
        lock.l_len = 1
        guard fcntl(descriptor, F_GETLK, &lock) == 0 else { return false }
        return lock.l_type != Int16(F_UNLCK)
    }

    private static func isPortRegistered(_ name: String) -> Bool {
        var bootstrap = mach_port_t(MACH_PORT_NULL)
        guard task_get_special_port(mach_task_self_, TASK_BOOTSTRAP_PORT, &bootstrap) == KERN_SUCCESS else {
            return false
        }
        defer { mach_port_deallocate(mach_task_self_, bootstrap) }
        var port = mach_port_t(MACH_PORT_NULL)
        guard bootstrapLookUp(bootstrap, name, &port) == KERN_SUCCESS else { return false }
        mach_port_deallocate(mach_task_self_, port)
        return true
    }
}
