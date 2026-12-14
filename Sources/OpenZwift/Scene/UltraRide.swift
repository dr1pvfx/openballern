#if DEBUG || OPENBALLERN_ULTRA
import Foundation
import Darwin
import simd

extension RideWorld {
    // Wire IDs are independent of picker order. Keep in sync with ERideWorld.
    var ultraID: UInt32 {
        switch self {
        case .real(let route): return route.isRoaming ? 9 : 0
        case .azure: return 1
        case .dunes: return 2
        case .fjord: return 3
        case .alpine: return 4
        case .blossom: return 5
        case .canyon: return 6
        case .ember: return 7
        case .midnight: return 8
        }
    }
}

/// A self-contained, droppable picture of a ride. Coordinates are
/// in metres relative to the course origin. No geographic fixes or profile IDs.
struct UltraRoad {
    static let count = 129
    private var world: RideWorld?
    private var start = -Double.infinity
    private var geometry = [Float]()

    mutating func packet(_ ride: Ride, moving: Bool, phase: Double = 0, rpm: Double? = nil,
                         camera: Int = 0, rig: UInt32 = 0, page: UInt32 = 0) -> Data? {
        guard (0...10_000_000).contains(ride.routeDistance),
              ride.speed.isFinite, ride.grade.isFinite else { return nil }
        let course = ride.world
        let steering = ride.roam?.pose
        let pose = steering?.roadPoint
        let block = pose == nil ? floor(ride.routeDistance / 32) * 32 - 16 : ride.routeDistance - 16
        // Re-importing a GPX can change its elevation without changing its ID.
        if pose != nil || start != block || course != world || course.track !== world?.track {
            geometry.removeAll(keepingCapacity: true)
            geometry.reserveCapacity(Self.count * 3)
            for i in 0..<Self.count {
                // In roam the host has already solved lane, grade and contact.
                // The tangent drives camera interpolation only. Never pave it.
                let p = pose.map { $0.p + $0.forward * Float(2 * i - 16) }
                    ?? course.sample(Float(block + 2 * Double(i))).p
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite else {
                    world = nil
                    return nil
                }
                // East/up/south in Swift -> north/east/up in Unreal.
                geometry.append(-p.z)
                geometry.append(p.x)
                geometry.append(p.y)
            }
            start = block
            world = course
        }

        // OBU2 uses little-endian words on both supported architectures.
        // Keep the entire datagram below Darwin's default 2 KiB local limit.
        var data = Data("OBU2".utf8)
        let cadence = moving ? rpm ?? Double(ride.rpm ?? 0) : 0
        let header = [Float(start), Float(ride.routeDistance), moving ? Float(ride.speed) : 0,
                      Float(ride.grade), Float(ride.watts), Float(cadence)]
        guard header.allSatisfy(\.isFinite), phase.isFinite, ride.elapsed.isFinite else { return nil }
        header.withUnsafeBytes { data.append(contentsOf: $0) }
        geometry.withUnsafeBytes { data.append(contentsOf: $0) }
        let view = (UInt32(clamping: camera) & ~0xf0) | (course.ultraID << 4)
        [rig, page, view].withUnsafeBytes { data.append(contentsOf: $0) }

        // Use the host's contact solver, including custom body dimensions, freewheel,
        // chain, cleats and breath. Only the local transforms cross the boundary.
        let model = (ride.rider.kit ?? .standard).model
        let bend = steering.map { Float($0.curvature) }
            ?? dot(course.sample(header[1] + 5).forward, course.sample(header[1]).right) / 5
        let load = bend * header[2] * header[2] / 9.81
        let lean = steering == nil ? min(0.23, max(-0.23, load)) : min(0.43, max(-0.43, atan(load)))
        var joints = Cyclist.skeleton(spin(-lean, south), phase: Float(phase),
            roll: Float(ride.routeDistance / Double(model.fit.wheelRadius)),
            activity: min(1.6, header[5]/90), model: model,
            effort: header[4] / Float(max(1, ride.rider.ftp)), body: ride.rider.body,
            time: Float(ride.elapsed), gaze: -min(0.19, max(-0.19, bend * header[2] * 0.7)))
        // Frames without an exposed chain have no drive links. Preserve the
        // fixed packet layout without changing any of the contact joints.
        if joints.count == 23 { joints += Array(repeating: joints[0], count: 9) }
        guard joints.count == 32 else { return nil }
        var packed = [Int16]()
        packed.reserveCapacity(224)
        for joint in joints {
            let p = joint.columns.3 * 10_000
            let q = simd_normalize(simd_quatf(joint)).vector * 32_767
            // Reflection changes the sign of a quaternion's axial vector.
            for n in [-p.z, p.x, p.y, q.z, -q.x, -q.y, q.w] {
                guard n.isFinite, abs(n) <= 32_767.5 else { return nil }
                packed.append(Int16(clamping: Int(n.rounded())))
            }
        }
        packed.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

/// One private, nonblocking datagram socket pair per launch. No network listener,
/// filesystem polling, command channel, or dependency on the editor's MCP server.
final class UltraChannel {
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

    // Live rides receive 1 when a camera frame ran. The packaged smoke test
    // also asks for a one-byte status while waiting for the full scene.
    func reply() -> UInt8? {
        var byte: UInt8 = 0
        return recv(output.fileDescriptor, &byte, 1, MSG_DONTWAIT) == 1 ? byte : nil
    }

    func acknowledged() -> Bool { reply() == 1 }
}

#if OPENBALLERN_ULTRA
import AppKit

#if DEBUG
func ultraEditor() -> Process? {
    guard let editor = ultraSetting("EDITOR"), let project = ultraSetting("PROJECT") else { return nil }
    let renderer = Process()
    renderer.executableURL = URL(fileURLWithPath: editor)
    renderer.arguments = [project, "-game", "-windowed", "-ResX=1280", "-ResY=720",
                          "-NoSplash", "-NoSound", "-NoLiveCoding", "-UltraStream"]
    if let cache = ultraSetting("CACHE") {
        renderer.arguments?.append("-ZenDataPath=\(cache)")
    }
    return renderer
}
#endif

@MainActor
enum UltraDisplay {
    static func present(_ game: Game) async {
        guard !game.previewOnly, !CommandLine.arguments.contains("--normal") else { return }
        #if DEBUG
        // Only a developer build may select an external editor and project.
        guard let renderer = ultraEditor() else { return }
        #else
        let renderer = Process()
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BallernUltra.app")
        guard let executable = Bundle(url: helper)?.executableURL else {
            game.problem = "ULTRA renderer is missing. Continuing in Normal."
            return
        }
        renderer.executableURL = executable
        renderer.arguments = ["-UltraStream", "-windowed", "-ResX=1600", "-ResY=900", "-NoSound", "-NoSplash"]
        #endif

        if !CommandLine.arguments.contains("--ultra") {
            let choice = NSAlert()
            choice.messageText = "Choose ride graphics"
            choice.informativeText = "ULTRA opens a second window for the Unreal road view. Keep this window open for routes, free roam and ride controls."
            choice.addButton(withTitle: "ULTRA")
            choice.addButton(withTitle: "Normal")
            guard choice.runModal() == .alertFirstButtonReturn else { return }
        }
        #if !DEBUG
        let agreement = "UltraRendererTerms1"
        if !UserDefaults.standard.bool(forKey: agreement) {
            let terms = NSAlert()
            terms.messageText = "Experimental ULTRA renderer"
            terms.informativeText = """
            You may use the embedded Unreal Engine technology only as part of openballern ULTRA. To the fullest extent allowed by law, openballern, Epic Games and its licensors disclaim all representations, warranties, conditions and liabilities related to that technology. Your statutory rights remain unaffected.

            openballern ULTRA uses Unreal® Engine. Unreal® is a trademark or registered trademark of Epic Games, Inc. in the United States of America and elsewhere.
            Unreal® Engine, Copyright 1998 – 2026, Epic Games, Inc. All rights reserved.
            """
            terms.addButton(withTitle: "Agree and use ULTRA")
            terms.addButton(withTitle: "Use Normal")
            guard terms.runModal() == .alertFirstButtonReturn else { return }
            UserDefaults.standard.set(true, forKey: agreement)
        }
        #endif
        do {
            let channel = try UltraChannel()
            let stream = try UltraStream(renderer)
            renderer.standardInput = channel.input
            try renderer.run()
            try? channel.input.close()
            // The camera window can fully occlude the host. Keep its sensor,
            // simulation and pose clocks responsive while Unreal is in front.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                 reason: "Drive the ULTRA ride view")
            let directory = stream.directory
            let observer = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: .main
            ) { _ in
                if renderer.isRunning { renderer.terminate() }
                // NSApplication termination can bypass actor deinitialization.
                try? FileManager.default.removeItem(at: directory)
            }
            let scene = game.scene
            let originallyHidden = scene?.isHidden ?? false
            defer {
                scene?.isHidden = originallyHidden
                NotificationCenter.default.removeObserver(observer)
                ProcessInfo.processInfo.endActivity(activity)
                if renderer.isRunning { renderer.terminate() }
            }
            var lastFrame = -Double.infinity
            while renderer.isRunning && !Task.isCancelled {
                let riding = game.active && !game.preview
                if let packet = stream.frame(game, moving: riding) {
                    stream.reportIssue(to: game)
                    channel.publish(packet)
                    let now = ProcessInfo.processInfo.systemUptime
                    if channel.acknowledged() { lastFrame = now }
                    // Keep the host HUD and controls. Restore Metal during a stall.
                    let hide = originallyHidden || (riding && now - lastFrame < 1)
                    if scene?.isHidden != hide { scene?.isHidden = hide }
                } else {
                    scene?.isHidden = originallyHidden
                }
                try await Task.sleep(nanoseconds: 33_333_333)
            }
            if !Task.isCancelled && renderer.terminationStatus != 0 {
                game.problem = "ULTRA stopped. Your ride is still open in Normal."
            }
        } catch is CancellationError {
            return
        } catch {
            game.problem = "Could not open ULTRA. Continuing in Normal."
        }
    }
}
#endif
#endif
