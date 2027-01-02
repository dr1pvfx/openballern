import SwiftUI
import MetalKit

@main @MainActor
enum OpenballernApp {
    static func main() throws {
        let command = CommandLine.arguments.dropFirst().first ?? ""
        switch command {
        #if DEBUG && os(macOS)
        case "--ridge-ride", "--ridge-check", "--ridge-capture", "--ridge-film":
            do { try RidgeHost.run(command) }
            catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
            return
        #endif
        case "--mcp":
            TrainerBridge().serve()
            return
        case "--desktop-previews", "--flat-previews", "--world-previews", "--design-previews", "--snapshots",
             "--grand-prix-previews", "--nordschleife-previews", "--track-previews", "--traffic-previews", "--real-previews", "--roam-previews", "--training-previews":
            #if DEBUG
            guard CommandLine.arguments.count == 3 else {
                FileHandle.standardError.write(Data("Usage: openballern \(command) OUTPUT_DIR\n".utf8))
                exit(2)
            }
            NSApplication.shared.setActivationPolicy(.prohibited)
            let directory = URL(fileURLWithPath: CommandLine.arguments[2])
            switch command {
            case "--desktop-previews": try DesktopPreview.render(to: directory)
            case "--world-previews": try WorldPreview.render(to: directory)
            case "--design-previews": try DesignPreview.render(to: directory)
            default: try snapshots(at: directory)
            }
            return
            #else
            FileHandle.standardError.write(Data("Preview rendering requires a development build.\n".utf8))
            exit(2)
            #endif
        default:
            break
        }
        // RideApp constructs Game immediately. Reject duplicates before loading
        // a rider, opening the recovery store or reconnecting saved devices.
        let instance: RideInstance
        do {
            instance = try RideInstance.acquire()
        } catch let failure as RideInstance.Failure {
            FileHandle.standardError.write(Data((failure.localizedDescription + "\n").utf8))
            if !CommandLine.arguments.contains("--background") {
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = failure.localizedDescription
                alert.informativeText = failure.recoverySuggestion ?? ""
                alert.addButton(withTitle: "Quit This Copy")
                app.activate()
                alert.runModal()
            }
            exit(EXIT_FAILURE)
        }
        let application = NSApplication.shared
        let delegate = RideApp(game: Game())
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime((delegate, instance)) { application.run() }
    }

    #if DEBUG
    // Render synthetic data only. Doesn't open a window, access the library or start a scan.
    private static func snapshots(at directory: URL) throws {
        var size = CGSize(width: 1440, height: 850)
        var game = Game(previewOnly: true)
        let scene = RideSceneView(frame: NSRect(origin: .zero, size: size), graphics: .saved())
        game.scene = scene
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func capture(_ name: String, model: ParkedTraffic.Kind? = nil, editor: ComputerSession? = nil,
                     picking: Int? = nil) throws {
            game.updateScene(moving: true)
            if let model {
                scene.parked = ParkedTraffic(id:1,kind:model,gap:1.55,speed:game.ride.speed)
            }
            let background = scene.snapshot()
            let hud = RideOverlay(game: game).frame(width: size.width, height: size.height)
            let overlay: NSImage
            if editor != nil || game.panel != nil || game.result != nil || game.expandedMap {
                // AppKit text fields, pickers and switches require a native view
                // hierarchy. SwiftUI ImageRenderer cannot render these controls.
                let rect = NSRect(origin: .zero, size: size)
                let host = NSHostingView(rootView: hud.overlay {
                    if let editor {
                        Paint.ink.opacity(0.52)
                        ComputerEditor(game: game, session: editor, picking: picking).clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                })
                host.sizingOptions = []
                let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                host.frame = rect
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(game.rewards == nil ? 0.06 : 0.7))
                host.layoutSubtreeIfNeeded()
                guard let pixels = host.bitmapImageRepForCachingDisplay(in: rect) else { throw CocoaError(.fileWriteUnknown) }
                host.cacheDisplay(in: rect, to: pixels)
                overlay = NSImage(size: size)
                overlay.addRepresentation(pixels)
                window.contentView = nil
            } else {
                guard let rendered = ImageRenderer(content: hud).nsImage else { throw CocoaError(.fileWriteUnknown) }
                overlay = rendered
            }
            let image = NSImage(size: size, flipped: false) { rect in
                background.draw(in: rect)
                overlay.draw(in: rect)
                return true
            }
            guard let raw = image.tiffRepresentation, let rep = NSBitmapImageRep(data: raw),
                  let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: directory.appendingPathComponent(name + ".png"))
        }
        if CommandLine.arguments[1] == "--nordschleife-previews" {
            guard let world = RideWorld(rawValue:"gpnordschleife") else { throw RealTrackError.coordinates }
            game.chooseWorld(world)
            game.panel = .worlds
            try capture("picker")
            var ride = Ride(rider:game.library.rider,source:.bluetooth,mode:.free,world:world)
            let power = SensorSample(watts:220,rpm:85,bpm:133)
            let stops: [(String,Double)] = [
                ("t13",2), ("hatzenbach",999), ("hocheichen",1872), ("flugplatz",2282),
                ("schwedenkreuz",3498), ("aremberg",3988), ("fuchsroehre",4475), ("adenauer-forst",5314),
                ("wehrseifen",7374), ("breidscheid",7989), ("exmuehle",8161), ("bergwerk",9018),
                ("kesselchen",10257), ("steilstrecke",11675), ("karussell-entry",12021),
                ("karussell",12084), ("hohe-acht",12550), ("wippermann",13500),
                ("bruennchen",14324), ("eiskurve",14749), ("pflanzgarten",15328), ("bellof",15948),
                ("mini-karussell",17004), ("galgenkopf",17724), ("doettinger-hoehe",18047),
                ("diner",19254), ("antoniusbuche",19805), ("nuerburg",19869), ("tiergarten",20130),
                ("hohenrain",20502), ("finish",20805), ("lap-two",20845)
            ]
            for (name,station) in stops {
                while ride.distance < station && ride.elapsed < 7200 {
                    ride.advance(seconds:min(1,(station-ride.distance)/30+0.01),sample:power)
                }
                game.camera = ["t13","diner","nuerburg","breidscheid","karussell-entry"].contains(name) ? 1 :
                    ["hocheichen","wippermann","galgenkopf","mini-karussell"].contains(name) ? 2 : 0
                game.showPreviewRide(ride)
                try capture(name)
            }
            return
        }
        if CommandLine.arguments[1] == "--grand-prix-previews" {
            let layouts = GrandPrix.circuits
            guard let first = layouts.first(where:{ $0.year == 2026 }) else { throw RealTrackError.coordinates }
            game.chooseWorld(.grandPrix(first))
            game.panel = .worlds
            try capture("GrandPrix")
            let views: [(String,String,Double)] = [
                ("gpmonza7","monza",-48), ("gpmonza7","chicane",588),
                ("gpmonza2","combined",3205), ("gpmonaco6","monaco",1610),
                ("gpmonaco6","harbour",2210), ("gpsuzuka2","suzuka",5360),
                ("gpsuzuka2","bridge",2267), ("gpspafrancorchamps4","spa",810),
                ("gplasvegas1","las-vegas",1750), ("gpsilverstone8","silverstone",-85),
                ("gpnurburgring1","nordschleife",1850), ("gpyasmarina2","yas-marina",4240),
                ("gpinterlagos2","interlagos",198), ("gpshanghai1","shanghai",137),
                ("gpmarinabay4","singapore",4310), ("gpavus1","avus",7740),
                ("gpmonza2","banking",6500), ("gpzandvoort5","zandvoort",893)
            ]
            for (id,name,at) in views {
                guard let world = RideWorld(rawValue:id) else { throw RealTrackError.coordinates }
                let station = at < 0 ? world.length+at : at
                var ride = Ride(rider:game.library.rider,source:.bluetooth,mode:.free,world:world)
                let power = SensorSample(watts:193,rpm:83,bpm:128)
                while ride.distance < station && ride.elapsed < 7200 {
                    ride.advance(seconds:min(2,(station-ride.distance)/24+0.02),sample:power)
                }
                game.showPreviewRide(ride)
                try capture(name)
            }
            return
        }
        if CommandLine.arguments[1] == "--flat-previews" {
            game.chooseWorld(.petalPath)
            game.panel = .worlds
            try capture("FlatLoops")
            let views: [(RideWorld, Double)] = [
                (.petalPath, 975), (.neonStraight, 2580), (.snowline, 1430), (.polarStraight, 1560),
                (.lavaFlow, 4010), (.coastStraight, 3730), (.copperFlats, 2760), (.desertStraight, 6160),
                (.petalPath, 2960)
            ]
            for (world, station) in views {
                var ride = Ride(rider: game.library.rider, source: .demo, mode: .free, world: world,
                                routeOffset: station)
                ride.advance(seconds: 2, sample: SensorSample(watts: 185, rpm: 85))
                game.showPreviewRide(ride)
                try capture(world.rawValue + "-\(Int(station))")
            }
            return
        }
        if CommandLine.arguments[1] == "--track-previews" {
            game.chooseWorld(.glenmore)
            game.panel = .worlds
            try capture("Track")
            var oval = Ride(rider: game.library.rider, source: .bluetooth, mode: .free, world: .glenmore)
            let power = SensorSample(watts: 185, rpm: 85, bpm: 132)
            oval.advance(seconds: 81, sample: power)
            game.showPreviewRide(oval)
            try capture("Flying200")
            oval.advance(seconds: 14, sample: power)
            game.showPreviewRide(oval)
            try capture("HomeStraight")
            oval.advance(seconds: 4, sample: power)
            game.showPreviewRide(oval)
            try capture("Lap")
            return
        }
        if CommandLine.arguments[1] == "--roam-previews" {
            // Exercise the same start gate, controls and Metal scene as a ride.
            // Only request tiles for the public Hamburg preset.
            game.chooseRoam(RoamDraft.presets[0])
            guard let track = game.world.track else { throw RealTrackError.coordinates }
            game.scenery.update(track: track, distance: 0, online: true, roam: game.ride.roam?.pose)
            game.conditions.update(track: track, distance: 0)
            let deadline = Date().addingTimeInterval(35)
            while game.scenery.snapshot == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            game.installStreets()
            guard game.canStart else {
                print(game.scenery.status, game.ride.roam?.status ?? "")
                throw URLError(.resourceUnavailable)
            }
            try capture("Roam-Setup")
            game.panel = .realLife
            try capture("Roam-Launch")
            game.panel = .setup
            game.start()
            game.advancePreview(seconds: 9)
            try capture("Free-Roam")
            let before = game.ride.roam?.pose.bearing
            _ = game.roamControls.keyDown(code: 124, characters: nil, repeating: false, shift: false, canSteer: game.canSteer)
            game.advancePreview(seconds: 0.3)
            _ = game.roamControls.keyUp(code: 124)
            guard game.ride.distance > 0, game.ride.roam?.pose.bearing != before else { throw RealTrackError.distance }
            try capture("Roam-Turn")
            game.expandedMap = true
            try capture("Roam-Map")
            print("Hamburg free roam", game.scenery.status, "roads", game.scenery.snapshot?.mapRoads.count ?? 0,
                  "buildings", game.scenery.snapshot?.buildingCount ?? 0, "metres", game.ride.distance,
                  "heading", before ?? 0, "to", game.ride.roam?.pose.bearing ?? 0)
            return
        }
        if CommandLine.arguments[1] == "--real-previews" {
            // Only the bundled public Hamburg example may trigger network
            // requests from this preview. Never load a local rider's tracks.
            var imported: Result<RealTrack,Error>?
            Task { @MainActor in
                do { imported = .success(try await RealResources.read(RealResources.url("Hamburg.gpx"),online:false)) }
                catch { imported = .failure(error) }
            }
            let deadline = Date().addingTimeInterval(35)
            while imported == nil && Date() < deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.025))
            }
            guard let track = try imported?.get() else { throw URLError(.timedOut) }
            game.chooseWorld(.real(track))
            game.liveEarth = true
            game.scenery.update(track:track,distance:1790,online:true)
            game.conditions.update(track:track,distance:1790)
            game.open(.realLife)
            try capture("Real-Routes")
            game.panel = .setup
            try capture("Real-Setup")
            while (game.scenery.snapshot == nil || game.conditions.current == nil) && Date() < deadline {
                RunLoop.main.run(until:Date().addingTimeInterval(0.1))
            }
            var ride = Ride(rider:game.library.rider,source:.demo,mode:.free,world:.real(track))
            ride.weather = game.conditions.current
            while ride.distance < 1790 && ride.elapsed < 900 {
                ride.advance(seconds:0.1,sample:SensorSample())
            }
            game.showPreviewRide(ride)
            try capture("Real-Ride")
            game.expandedMap = true
            try capture("Real-Map")
            game.expandedMap = false
            game.camera = 2
            try capture("Real-Cockpit")
            print("Hamburg",track.length,"m",game.scenery.status,"buildings",game.scenery.snapshot?.buildingCount ?? 0,
                  "roads",game.scenery.snapshot?.mapRoads.count ?? 0,game.conditions.status,ride.weather?.wind ?? 0,"m/s")
            return
        }
        if CommandLine.arguments[1] == "--training-previews" {
            game.advancePreview(seconds: 5)
            game.open(.setup)
            game.source = .bluetooth
            game.startFreeERG = true
            try capture("Free-Setup")
            game.mode = .workout
            try capture("Workouts")
            game.panel = .training
            game.selected = WorkoutLibrary.sessions.first { $0.source == .short }!.workout
            try capture("Workout-Library")
            game.selected = WorkoutLibrary.sessions.first { $0.heartPercent == 79 }!.workout
            try capture("Heart-Rate")
            game.selected = WinterPlan.sessions[8 * 4].workout
            try capture("Winter-Plan")
            game.panel = .setup
            game.selected = .sweetSpot
            game.mode = .ramp
            try capture("Ramp")
            game.rampProtocol = .lite
            try capture("Lite")
            game.panel = .workouts
            try capture("Builder")
            var ramp = Ride(rider: game.library.rider, source: .bluetooth, mode: .ramp)
            for watts in stride(from: 80, through: 320, by: 20) {
                ramp.advance(seconds: watts == 80 ? 300 : 60, sample: .init(watts: watts, rpm: 88, bpm: 145))
            }
            game.showPreviewRide(ramp)
            try capture("Ramp-Effort")
            game.finish()
            try capture("FTP-Result")
            game.applyFTP()
            game.changeRide()
            game.mode = .free
            game.startFreeERG = true
            game.source = .demo
            game.start()
            game.advancePreview(seconds: 90)
            try capture("Free-ERG")
            game.toggleFreeERG()
            try capture("Free-Gears")
            game.feedback = nil
            var coached = Ride(rider: game.library.rider, source: .bluetooth, mode: .workout, workout: .endurance)
            for (name, seconds) in [("Workout-Next", 294), ("Workout-Pacing", 48), ("Workout-Drink", 380)] {
                for _ in 0..<seconds {
                    coached.advance(seconds: 1, sample: .init(watts: coached.target, rpm: 87, bpm: 132))
                }
                game.showPreviewRide(coached)
                try capture(name)
            }
            for (name, width, height) in [("Workout-Small", 940, 632), ("Workout-Wide", 1920, 900)] {
                size = CGSize(width: width, height: height)
                scene.setFrameSize(size)
                try capture(name)
            }
            size = CGSize(width: 1440, height: 850)
            scene.setFrameSize(size)
            var steady = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
            steady.advance(seconds: 300, sample: .init(watts: 275, rpm: 94, bpm: 164))
            steady.advance(seconds: 45, sample: .init(watts: 158, rpm: 80, bpm: 143))
            game.showPreviewRide(steady)
            for page in RideComputerPage.allCases {
                game.hudSettings.page = page
                game.hudSettings.showStats = page == .averages
                try capture("Computer-" + page.rawValue)
            }
            game.hudSettings.showStats = false
            var pulse = 110.0
            var history = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
            for second in 0..<2730 {
                let t = Double(second)
                let interval = [145, 210, 280, 170, 245, 325, 145][(second / 120) % 7]
                let watts = interval + Int(17 * sin(t / 9) + 10 * sin(t / 2))
                let rpm = 80 + interval / 20 + Int(6 * cos(t / 16))
                pulse += (90 + Double(watts) * 0.26 - pulse) / 23
                history.advance(seconds: 1, sample: .init(watts: watts, rpm: rpm, bpm: Int(pulse)))
            }
            game.showPreviewRide(history)
            game.hudSettings.page = .fiveMinutes
            game.hudSettings.showGraph = true
            try capture("History-Full")
            game.hudSettings.graphRange = .fifteen
            game.hudSettings.graphCadence = true
            try capture("History-15min")
            game.hudSettings.dockGraph()
            let editor = ComputerSession(settings: game.hudSettings)
            editor.index = 0
            editor.current = ComputerPage(name: "Intervals", layout: .grid,
                                          fields: [.averagePower, .power5min, .cadence5min, .heartChange])
            try capture("Computer-Editor", editor: editor)
            try capture("Computer-Field", editor: editor, picking: 1)
            editor.save()
            try capture("Computer-Compact")
            editor.current = ComputerPage(name: "Tempo", layout: .focus, fields: [.power5min, .averageHeart, .speed])
            editor.save()
            try capture("Computer-Focus")
            editor.section = .topLeft
            editor.hud.topLeft = HUDFields(layout: .focus, fields: [.power5min, .averageHeart, .cadence])
            editor.hud.topCenter = HUDFields(layout: .strip, fields: [.speed, .distance, .averagePower, .elapsed])
            editor.hud.stats = HUDFields(layout: .strip, fields: [.averageSpeed, .work, .heartChange, .cda])
            editor.hud.bindings = ["clickLeft": .previousPage, "clickRight": .nextPage,
                                   "clickA": .stats, "padLB": .compactGraph, "shift.h": .editLeft]
            try capture("HUD-Left", editor: editor)
            try capture("HUD-Field", editor: editor, picking: 0)
            editor.section = .topCenter
            try capture("HUD-Center", editor: editor)
            editor.section = .controls
            try capture("HUD-Controls", editor: editor)
            editor.save()
            game.hudSettings.showStats = true
            try capture("HUD-Custom")
            editor.section = .transparency
            for value in [0, 65, 100] {
                editor.hud.transparency = value
                editor.save()
                if value == 65 { try capture("HUD-Transparency", editor: editor) }
                try capture("HUD-Transparency-\(value)")
            }
            game.hudSettings.saveHUD(HUDConfiguration())
            game.hudSettings.save(ComputerPage.presets)
            game.hudSettings.page = .fiveMinutes
            game.hudSettings.compactGraph = false
            game.hudSettings.showGraph = true
            game.hudSettings.showStats = true
            size = CGSize(width: 940, height: 632)
            scene.setFrameSize(size)
            game.showPreviewRide(coached)
            try capture("History-Small")
            // Exercise the busiest corner without a network or connected trainer.
            size = CGSize(width:1170, height:715)
            scene.setFrameSize(size)
            let track = try RealTrack(name:"Valley road", coordinates:[
                .init(latitude:53,longitude:10,elevation:0), .init(latitude:53.03,longitude:10,elevation:10)
            ])
            var drafting = Ride(rider:game.library.rider,source:.bluetooth,mode:.free,world:.real(track),freeERG:155)
            drafting.weather = RideWeather(time:Date(),temperature:12,pressure:1010,precipitation:1,
                                           clouds:95,wind:16,from:180,code:63,daylight:true)
            drafting.advance(seconds:65,sample:.init(watts:155,rpm:85,bpm:121),draftReduction:0.22)
            game.showPreviewRide(drafting)
            try capture("History-Drafting")
            game.hudSettings.showGraph = false
            game.hudSettings.page = .power
            try capture("Route-Drafting")

            var library = Library()
            let base = WorkoutLibrary.sessions.filter { $0.focus == .aerobic && $0.workout.duration == 2700 }
            for (item, count) in zip(base, [2, 0, 5]) {
                for _ in 0..<count {
                    var completed = Ride(rider: library.rider, source: .bluetooth, mode: .workout, workout: item.workout)
                    completed.advance(seconds: 2700, sample: .init(watts: 150, rpm: 85, bpm: 130))
                    library.history.append(completed.summary)
                }
            }
            size = CGSize(width: 1152, height: 720)
            scene.setFrameSize(size)
            game = Game(previewOnly: true, previewLibrary: library)
            game.scene = scene
            game.mode = .workout
            game.selected = base[2].workout
            game.panel = .training
            try capture("Workout-Featured")
            return
        }
        if CommandLine.arguments[1] == "--traffic-previews" {
            game.setTraffic(true)
            game.open(.setup)
            try capture("Setup")
            var ride = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
            ride.traffic = TrafficFlow(seed: 4)
            let sample = SensorSample(watts: 185, rpm: 85, bpm: 140)
            var display = ride
            display.advance(seconds:8,sample:sample)
            game.showPreviewRide(display)
            for body in TrafficCar.Body.allCases {
                let paint = TrafficFlow.colors[body.rawValue % TrafficFlow.colors.count]
                try capture("Car-\(body)",model:.car(TrafficCar(body:body,paint:paint)))
            }
            for model in TrafficScooter.allCases {
                try capture("Scooter-\(model)",model:.scooter(model))
            }
            for name in ["Scooter","Parked-Car"] {
                while ride.traffic.parked?.canAct != true && ride.elapsed < 90 {
                    ride.advance(seconds:0.05,sample:sample)
                }
                guard let item = ride.traffic.parked, item.canAct else { throw CocoaError(.fileWriteUnknown) }
                game.showPreviewRide(ride)
                try capture(name)
                game.interactWithTraffic(item.id)
                ride = game.ride
                // Resolve contact before the small mirror can fly clear of the toe.
                while let object = ride.traffic.parked, object.impactAge == nil, ride.elapsed < 100 {
                    let until = (object.gap - object.contact) / max(ride.speed,1)
                    ride.advance(seconds:min(0.05,max(0.001,until)),sample:sample)
                }
                game.showPreviewRide(ride)
                try capture(name + "-Contact")
                ride.advance(seconds:0.22,sample:sample)
                game.showPreviewRide(ride)
                try capture(name + "-Hit")
            }
            while ride.traffic.pass == nil && ride.elapsed < 245 {
                ride.advance(seconds: 0.1, sample: sample)
            }
            guard let pass = ride.traffic.pass else { throw CocoaError(.fileWriteUnknown) }
            ride.advance(seconds: 2 - pass.age, sample:sample)
            game.showPreviewRide(ride)
            try capture("Close-Pass")
            ride.advance(seconds: TrafficPass.reportOpens + 0.1 - 2, sample: sample)
            game.showPreviewRide(ride)
            try capture("Traffic")
            game.camera = 2
            try capture("Cockpit")
            game.camera = 0
            ride.advance(seconds: 0.7, sample: sample)
            game.showPreviewRide(ride)
            try capture("Cutin")
            game.reportCar(pass.id)
            try capture("Reported")
            game.finish()
            try capture("Traffic-Rewards")
            return
        }
        game.advancePreview(seconds: 2)
        try capture("free")
        game.camera = 4
        try capture("side")
        game.camera = 0
        game.open(.setup)
        try capture("setup")
        game.panel = .speed
        try capture("speed-model")
        game.panel = .worlds
        try capture("worlds")
        game.panel = .online
        try capture("online")
        game.panel = .friends
        try capture("friends-login")
        game.panel = .devices
        try capture("devices")
        game.panel = .workouts
        try capture("builder")
        game.panel = .coach
        try capture("coach")
        game.panel = .riders
        try capture("riders")
        game.panel = .setup
        game.source = .bluetooth
        try capture("bluetooth")
        game.source = .demo
        game.mode = .ramp
        try capture("ramp")
        game.mode = .workout
        game.start()
        game.advancePreview(seconds: 685)
        try capture("workout")
        game.finish()
        try capture("finish")
        game.changeRide()
        game.openCareer()
        try capture("new-career")
        game.careerTab = .stats
        try capture("new-stats")

        // Synthetic local profiles exercise scoring, per-rider separation, and
        // kit changes on the same renderer. No trainer, library file or network.
        var library = Library()
        library.riders[0].name = "Alex"
        library.riders[0].weeklyMinutes = 150
        library.riders[0].showGhost = true
        library.riders[0].trackedChallengeID = "week.time"
        library.riders[0].featuredBadgeID = "km.100"
        library.riders += [Rider(name: "Mika", kit: RiderKit(jersey: .mint)), Rider(name: "Jamie")]
        let now = Date()
        for index in 0..<18 {
            let rider = library.riders[index < 13 ? 0 : (index % 2 + 1)]
            var activity = Ride(rider: rider, source: .bluetooth, mode: index % 4 == 2 ? .workout : .free, workout: .endurance)
            let seconds = 1060 + (index * 401) % 1410
            let watts = 145 + index * 3
            for t in stride(from: 0, to: seconds, by: 10) {
                let extra = (t + 10 * index) % 360 < 30 ? 42 : Int(13 * sin(Double(t) / 30))
                activity.advance(seconds: Double(min(10, seconds - t)),
                                 sample: SensorSample(watts: watts + extra, rpm: 87, bpm: 132))
            }
            var item = activity.summary
            item.date = Calendar.current.date(byAdding: .day, value: -2 * index, to: now)!
            library.appendRide(item, points: activity.points)
        }
        game = Game(previewOnly: true, previewLibrary: library)
        game.scene = scene
        var kit = RiderKit(jersey: .raspberry, pattern: .sash, helmet: .pearl, shell: .stripe)
        kit.select(.brff)
        game.saveKit(kit)
        game.showRiderPicker()
        try capture("rider-picker")
        game.chooseRider(library.rider)
        try capture("rider-sign-in")
        game.close()
        game.openCareer()
        for tab in CareerTab.allCases {
            game.careerTab = tab
            try capture(tab.rawValue.lowercased())
        }
        game.openCareer(.garage, showBikes: true)
        try capture("bikes")
        game.open(.setup)
        try capture("ghost-setup")
        var reference = Ride(rider: game.library.rider, source: .bluetooth, mode: .free)
        reference.advance(seconds: 35, sample: SensorSample(watts: 171, rpm: 89, bpm: 125))
        game.showPreviewRide(reference)
        try capture("ghost")
        var trainerRide = Ride(rider: game.library.rider, source: .bluetooth, mode: .workout,
                               workout: Workout(name: "Coastal tempo", blocks: [.init("Warm up", 300, 55),
                                   .init("Tempo", 2700, 85), .init("Cool down", 300, 50)]))
        trainerRide.advance(seconds: 300, sample: SensorSample(watts: 120, rpm: 85, bpm: 115))
        trainerRide.advance(seconds: 1680, sample: SensorSample(watts: 195, rpm: 94, bpm: 146))
        game.showPreviewRide(trainerRide)
        try capture("tracking")
        trainerRide.advance(seconds: 1020, sample: SensorSample(watts: 196, rpm: 94, bpm: 146))
        trainerRide.advance(seconds: 300, sample: SensorSample(watts: 109, rpm: 82, bpm: 136))
        game.showPreviewRide(trainerRide)
        game.finish()
        try capture("rewards")
        size = CGSize(width: 940, height: 632)
        try capture("small-rewards")
        game.openCareer(.garage)
        try capture("small-garage")
        game.changeRide()
        try capture("small-setup")
    }
    #endif
}

/// The local key monitor filters out other windows, menus and shortcuts
/// before these controls run. Repeating adjustments are intentional.
enum DriveShortcut: Equatable {
    case shift(Int), toggleERG

    init?(keyCode: UInt16, characters: String?, repeating: Bool) {
        switch keyCode {
        case 126, 124: self = .shift(1)
        case 125, 123: self = .shift(-1)
        default:
            switch characters?.lowercased() {
            case "+", "=": self = .shift(1)
            case "-": self = .shift(-1)
            case "e" where !repeating: self = .toggleERG
            default: return nil
            }
        }
    }

    @MainActor func perform(in game: Game) {
        switch self {
        case .shift(let direction): game.shift(direction)
        case .toggleERG: if game.canToggleFreeERG { game.toggleFreeERG() }
        }
    }
}

@MainActor
final class RideApp: NSObject, NSApplicationDelegate {
    private let game: Game
    private var window: NSWindow!
    private var keyMonitor: Any?
    private var desktop: DesktopController!
    private var updates: AppUpdates?

    init(game: Game) { self.game = game }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let visible = NSScreen.main?.visibleFrame.size ?? .init(width: 1440, height: 900)
        let size = NSSize(width: min(1512, visible.width * 0.94), height: min(920, visible.height * 0.90))
        let rect = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = AppIdentity.name
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentMinSize = NSSize(width: 940, height: 632)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Paint.ink)
        let root = NSView(frame: rect)
        root.wantsLayer = true
        let scene = RideSceneView(frame: rect, graphics: .saved())
        game.scene = scene
        let overlay = NSHostingView(rootView: RideOverlay(game: game))
        overlay.sizingOptions = []
        overlay.frame = rect
        overlay.wantsLayer = true
        for child in [scene, overlay] as [NSView] {
            child.autoresizingMask = [.width, .height]
            root.addSubview(child)
        }
        window.contentView = root
        window.center()
        desktop = DesktopController(game: game, window: window)
        updates = AppUpdates { [weak game] in
            guard let game else { return false }
            return (game.preview || game.result != nil) && !game.devices.releasing
        }
        game.updateInProgress = { [weak self] in self?.updates?.isInProgress == true }
        setupMenu()
        game.roamControls.focused = false
        game.roamControls.enableGamepad()
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification] {
            center.addObserver(self, selector: #selector(inputFocusChanged), name: name, object: window)
        }
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification,
                     NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            center.addObserver(self, selector: #selector(inputFocusChanged), name: name, object: nil)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.key(event) == true } ? nil : event
        }
        window.makeKeyAndOrderFront(nil)
        if !CommandLine.arguments.contains("--background") { NSApp.activate(ignoringOtherApps: true) }
        game.startClock()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard game.desktopActive else { return true }
        desktop.returnToGame()
        return false
    }

    // The overlay is a nonactivating panel. Closing a transient popover
    // while the game window is hidden can leave AppKit with no main window.
    // Only the main window's own close request or Quit should end the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard game.prepareForQuit() else {
            desktop?.returnToGame()
            return .terminateCancel
        }
        guard game.devices.releasing else { return .terminateNow }
        Task { @MainActor in
            let until = ProcessInfo.processInfo.systemUptime + 3.5
            while game.devices.releasing && ProcessInfo.processInfo.systemUptime < until {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        desktop.shutDown()
        game.shutdown()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    @objc private func inputFocusChanged(_ note: Notification) {
        game.roamControls.focused = window.isKeyWindow && NSApp.isActive &&
            note.name != NSMenu.didBeginTrackingNotification && note.name != NSWindow.didResignKeyNotification &&
            note.name != NSApplication.didResignActiveNotification
        if !game.roamControls.focused { game.online.voice.release() }
    }

    private func key(_ event: NSEvent) -> Bool {
        // Always release by physical key code, even when modifiers, sheets
        // or the active panel changed since the corresponding press.
        if event.type == .keyUp {
            game.mappedKeysDown.remove(event.keyCode)
            game.online.voice.input(.keyboard(event.keyCode), down: false)
            return game.roamControls.keyUp(code: event.keyCode) && game.canSteer && event.window === window
        }
        guard !game.desktopActive, game.exportRide == nil, game.computerEditor == nil, window.attachedSheet == nil else { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if event.keyCode == 53 && game.usesControl {
            game.finish()
            return true
        }
        guard event.window === window else { return false }
        if event.keyCode == 53 {
            if game.panel == .career { game.close() }
            else if game.result != nil { game.changeRide() }
            else if game.panel != nil { game.close() }
            else if game.minimal { game.minimal = false }
            else { game.open(.setup) }
            return true
        }
        guard game.panel == nil && game.result == nil else { return false }
        if let key = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers,
           game.handleRideKey(key, shift: event.modifierFlags.contains(.shift), repeating: event.isARepeat,
                              code: event.keyCode) { return true }
        if game.roamControls.keyDown(code: event.keyCode, characters: event.charactersIgnoringModifiers,
                                     repeating: event.isARepeat, shift: event.modifierFlags.contains(.shift),
                                     canSteer: game.canSteer) { return true }
        if let shortcut = DriveShortcut(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                        repeating: event.isARepeat) {
            shortcut.perform(in: game)
            return true
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "k":
            guard game.canTalk else { return false }
            if !event.isARepeat { game.online.voice.input(.keyboard(event.keyCode), down: true) }
        #if DEBUG
        case "w": game.adjustDemo(10)
        case "s": game.adjustDemo(-10)
        #endif
        case " ": if !event.isARepeat { game.pause() }
        case "t":
            if !event.isARepeat {
                if game.ride.roam != nil { game.flash("Traffic requires a fixed route"); return true }
                game.setTraffic(!game.trafficEnabled)
                game.flash(game.trafficEnabled ? (game.preview ? "Traffic on · Start a ride to play" : "Traffic on") : "Traffic off")
            }
        case "x":
            if !event.isARepeat, let id = game.ride.traffic.parked?.id { game.interactWithTraffic(id) }
        case "a":
            if !event.isARepeat, let id = game.ride.traffic.pass?.id { game.reportCar(id) }
        case "p": game.openCareer()
        case "l": game.open(.online)
        case "j": game.open(.friends)
        case "r": if game.preview { game.open(.worlds) }
        case "i":
            if !event.isARepeat, game.preview { game.open(.realLife) }
        case "v":
            if !event.isARepeat, game.ride.world.track != nil { game.expandedMap.toggle() }
        case "g" where event.modifierFlags.contains(.shift):
            if !event.isARepeat, !game.preview, !game.minimal, !game.expandedMap { game.hudSettings.showGraph.toggle() }
        case "g": game.openCareer(.garage)
        case "b": game.openCareer(.garage, showBikes: true)
        case "o": if !event.isARepeat { desktop.enter() }
        case "m": game.open(.setup)
        case "d": if !event.isARepeat { game.open(.devices) }
        case "h": if !event.isARepeat { game.minimal.toggle() }
        case "c": if !event.isARepeat { game.nextCamera() }
        case "n": if game.active && !event.isARepeat { game.skip() }
        case "f": if !event.isARepeat { game.finish() }
        default: return false
        }
        return true
    }

    @objc private func toggleDesktop() {
        if game.desktopActive { desktop.returnToGame() }
        else if game.panel != nil || game.result != nil { game.flash("Close the ride menu or results first") }
        else { desktop.enter() }
    }

    private func setupMenu() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: name)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        let app = menu(AppIdentity.name)
        app.addItem(withTitle: "About \(AppIdentity.name)", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        updates?.addMenuItem(to: app)
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(AppIdentity.name)", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit \(AppIdentity.name)", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        let edit = menu("Edit")
        for (label, action, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let view = menu("View")
        let hud = view.addItem(withTitle: "Toggle Desktop HUD", action: #selector(toggleDesktop), keyEquivalent: "o")
        hud.keyEquivalentModifierMask = [.command, .shift]
        hud.target = self
        let full = view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        view.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = bar
    }
}
