#if os(macOS)
import AppKit
import Darwin

/// Only a graphical ride owns the rider library and Bluetooth session.
/// The kernel releases this lock even when the process crashes.
final class RideInstance {
    enum Failure: LocalizedError {
        case alreadyRunning
        case unavailable

        var errorDescription: String? {
            switch self {
            case .alreadyRunning: return "openballern is already running"
            case .unavailable: return "Couldn’t open the rider library"
            }
        }

        var recoverySuggestion: String? {
            switch self {
            case .alreadyRunning:
                return "Use the open window to keep riding. To switch versions, finish and save your ride, then quit the other copy with ⌘Q before opening this one."
            case .unavailable:
                return "Check that you can write to the OpenZwift folder in Application Support, then try again."
            }
        }
    }

    private let descriptor: Int32

    @MainActor
    static func acquire() throws -> RideInstance {
        // Older builds don't take the lock. Ignore background bridges and preview tools.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "local.openzwift.ride")
        let otherRide = running.contains {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                $0.activationPolicy == .regular && $0.isFinishedLaunching && !$0.isTerminated
        }
        return try RideInstance(directory: Library.folder, otherRide: otherRide)
    }

    init(directory: URL, otherRide: Bool) throws {
        guard !otherRide else { throw Failure.alreadyRunning }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw Failure.unavailable
        }
        // Keep the file in place. Unlinking could let another copy lock a different inode.
        let path = directory.appendingPathComponent(".ride.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard fd >= 0 else {
            throw errno == EWOULDBLOCK ? Failure.alreadyRunning : Failure.unavailable
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
#endif
