#if DEBUG && targetEnvironment(simulator)
import UIKit

/// A deterministic, in-memory ride through the installed app, independent of
/// XCTest's host automation service. No trainer, gamepad, account or user files.
enum SimulatorCheck {
    static let enabled = CommandLine.arguments.contains("--check-ride")

    @MainActor static func run(_ game: Game) async {
        guard game.previewOnly, game.source == .demo, game.panel == .setup else { fatalError("Expected demo setup") }
        try? await Task.sleep(for: .seconds(1))
        let tracks = RealTrack.premade()
        precondition(tracks.count == 6)
        precondition(WorldPicker.pictures.count == 8)
        guard let scene = game.scene else { fatalError("No ride view") }
        for world in RideWorld.allCases {
            game.chooseWorld(world)
            game.start()
            game.advancePreview(seconds: 5)
            precondition(game.active && game.ride.distance > 0 && game.ride.world == world)
            game.updateScene(moving: true)
            try? await Task.sleep(for: .milliseconds(350))
            precondition(scene.snapshot().cgImage != nil, "Metal frame missing")
            let gear = game.ride.gear
            game.shift(1)
            precondition(game.ride.gear == gear + 1)
            game.toggleFreeERG()
            precondition(game.ride.target != nil)
            game.nextCamera()
            game.interruptRide()
            precondition(game.paused)
            game.pause()
            precondition(game.active)
            game.finish()
            precondition(game.result != nil && game.library.history.isEmpty)
            game.changeRide()
            print("Checked", world.name)
        }
        for mode in [Mode.workout, .ramp, .twenty] {
            game.chooseWorld(.real(tracks[0]))
            game.mode = mode
            game.start()
            game.advancePreview(seconds: 10)
            game.updateScene(moving: true)
            precondition(game.ride.mode == mode && game.ride.distance > 0 && game.ride.target != nil)
            try? await Task.sleep(for: .milliseconds(350))
            precondition(scene.snapshot().cgImage != nil)
            game.finish()
            game.changeRide()
        }
        print("iPad ride checks passed")
        exit(0)
    }
}
#endif
