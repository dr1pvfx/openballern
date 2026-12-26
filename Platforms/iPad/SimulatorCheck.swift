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
        precondition(WorldPicker.pictures.count == RideWorld.allCases.count)
        guard let scene = game.scene else { fatalError("No ride view") }
        for world in RideWorld.allCases {
            RideChoice.free.select(in: game)
            RideChoice.worlds.select(in: game)
            precondition(game.panel == .worlds)
            game.chooseWorld(world)
            RideChoice.start.select(in: game)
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
        let sessions: [(RideSession, Mode)] = [(.workout(.endurance), .workout), (.ramp(.lite), .ramp), (.twenty, .twenty)]
        for (session, mode) in sessions {
            RideChoice.workouts.select(in: game)
            precondition(game.panel == .training)
            session.select(in: game)
            RideChoice.realWorld.select(in: game)
            precondition(game.panel == .realLife)
            game.chooseRoute(tracks[0])
            precondition(game.mode == mode && game.panel == .setup && game.world.track?.sourceRoute == tracks[0])
            RideChoice.start.select(in: game)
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
