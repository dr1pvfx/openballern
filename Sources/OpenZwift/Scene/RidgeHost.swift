#if DEBUG && os(macOS)
import AppKit
import Darwin

/// A private, droppable socket pair. The renderer inherits its end as
/// stdin. Neither side opens a network listener or polls files per frame.
final class RidgeChannel {
    let input: FileHandle
    private let output: FileHandle

    init() throws {
        var sockets = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &sockets) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        input = FileHandle(fileDescriptor: sockets[0], closeOnDealloc: true)
        output = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
    }

    @discardableResult
    func publish(_ packet: Data) -> Bool {
        packet.withUnsafeBytes {
            send(output.fileDescriptor, $0.baseAddress, $0.count, MSG_DONTWAIT | MSG_NOSIGNAL) == $0.count
        }
    }

    func reply() -> UInt8? {
        var byte: UInt8 = 0
        return recv(output.fileDescriptor, &byte, 1, MSG_DONTWAIT) == 1 ? byte : nil
    }
}

@MainActor
enum RidgeHost {
    private struct Failure: LocalizedError {
        let message: String
        init(_ text: String) { message = text }
        var errorDescription: String? { message }
    }

    static func run(_ command: String) throws {
        let arguments = CommandLine.arguments.dropFirst(2)
        let testing = command != "--ridge-ride"
        let filming = command == "--ridge-film"
        let sensors = !testing && arguments.elementsEqual(["--sensors"])
        guard sensors || arguments.isEmpty else { throw Failure("Unexpected arguments to \(command)") }
        let env = ProcessInfo.processInfo.environment
        guard let editor = env["OPENBALLERN_RIDGE_EDITOR"], let project = env["OPENBALLERN_RIDGE_PROJECT"],
              editor.hasPrefix("/"), project.hasPrefix("/") else {
            throw Failure("Set OPENBALLERN_RIDGE_EDITOR and OPENBALLERN_RIDGE_PROJECT to absolute paths.")
        }

        // Only the explicit sensor mode may touch pairing preferences,
        // lock the local rider library or access Bluetooth.
        let instance = try sensors ? RideInstance.acquire() : nil
        defer { withExtendedLifetime(instance) {} }
        let devices = sensors ? BikeDevices() : nil
        let paired = devices?.rows.filter { $0.role == .trainer || $0.role == .heart } ?? []
        if sensors {
            guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else {
                throw Failure("Use the bundled openballern-dev.app executable for Bluetooth.")
            }
            guard paired.contains(where: { $0.role == .trainer }) else {
                throw Failure("Pair a trainer in openballern first, then quit it before starting this demo.")
            }
        }
        defer {
            devices?.stopScan()
            devices?.disconnect(.trainer)
            devices?.disconnect(.heart)
        }

        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("ridge-" + UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let track = try ValSerra.track()
        try ValSerra.rig().write(to: directory.appendingPathComponent("1"))
        try ValSerra.course(track).write(to: directory.appendingPathComponent("2"))
        var session = RidgeRide(track: track, sensors: sensors)
        if testing {
            let start = Double(env["OPENBALLERN_RIDGE_START"] ?? "90") ?? 90
            guard (0..<track.length).contains(start) else { throw Failure("Start must be within one lap.") }
            while session.distance < start && session.ride.elapsed < 1800 {
                session.advance(seconds: 0.1, now: session.ride.elapsed + 0.1)
            }
        }

        let channel = try RidgeChannel()
        let renderer = Process()
        renderer.executableURL = URL(fileURLWithPath: editor)
        var options = [project, "-game", "-windowed", "-ResX=1280", "-ResY=720", "-NoSplash",
                       "-NoLiveCoding", "-metalsm6", "-UltraData=\(directory.path)", "-corelimit=2"]
        if let cache = env["OPENBALLERN_RIDGE_CACHE"] { options.append("-ZenDataPath=\(cache)") }
        if testing {
            options += ["-unattended", "-NoSound", "-NoCrashDialog"]
            if filming {
                options += ["-RenderOffscreen", "-RidgeFilm", "-benchmark", "-fps=30"]
            } else {
                options += command == "--ridge-check" ? ["-nullrhi", "-RidgeCheck"] : ["-RenderOffscreen", "-RidgeCapture"]
            }
        }
        if let args = env["OPENBALLERN_RIDGE_ARGS"] {
            options.insert(contentsOf: args.split(whereSeparator: \.isWhitespace).map(String.init), at: 1)
        }
        renderer.arguments = options
        renderer.standardInput = channel.input
        try renderer.run()
        defer { if renderer.isRunning { renderer.terminate() } }
        try channel.input.close()
        let process = ProcessInfo.processInfo
        let activity = process.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                             reason: "Drive the Val Serra ride")
        defer { process.endActivity(activity) }
        let start = process.systemUptime
        var previous = start
        var ready = false
        var finished: Double?
        var nextScan = start
        while renderer.isRunning {
            let now = process.systemUptime
            while let byte = channel.reply() {
                switch byte {
                case 1: ready = true
                case 7 where testing:
                    if finished == nil { finished = now }
                case 5 where filming: session.command(byte)
                case 8 where filming: session.nextFilmFrame()
                default: if !filming { session.command(byte) }
                }
            }
            if let finished {
                guard now - finished < 120 else { throw Failure("Renderer did not shut down.") }
                channel.publish(Data("STOP".utf8))
            } else {
                guard (!testing && ready) || now - start < (filming ? 7200 : 1800) else {
                    throw Failure("Renderer did not respond.")
                }
                if ready && !filming {
                    if let devices, now >= nextScan {
                        // Only reconnect the saved power source and optional HR
                        // monitor. Never request FTMS control or pair new gear.
                        for device in paired where !devices.isSelected(device) { devices.connect(device) }
                        nextScan = now + 32
                    }
                    let sample = SensorSample(watts: devices?.watts, rpm: devices?.cadence, bpm: devices?.heartRate)
                    session.advance(seconds: min(0.25, now - previous), now: now, sample: sample,
                                    animationRPM: devices?.animationRPM, cadenceAt: devices?.cadenceAt)
                }
                channel.publish(try session.frame())
            }
            previous = now
            if sensors { RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 60)) }
            else { Thread.sleep(forTimeInterval: 1.0 / 60) }
        }
        guard renderer.terminationStatus == 0, ready, !testing || finished != nil else {
            throw Failure("Unreal exited before completing the ride (status \(renderer.terminationStatus)).")
        }
    }
}
#endif
