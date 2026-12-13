import XCTest
import simd
@testable import OpenZwift

final class BikeDetailTests: XCTestCase {
    func testCranksHaveDistinctForgingsAndCorrectChainrings() throws {
        var kit = RiderKit.standard
        kit.select(.vanyon)
        var shapes = Set<[V3]>()
        for group in BikeGroupset.catalog {
            let build = try DesignCatalog.applying(["crankset":group.name],to:kit)
            var mesh = WorldMesh()
            BikeRunningGear.append(to:&mesh,kit:build)
            let crank = mesh.vertices.filter { $0.normal.w == 8 }
            // Compare only the swept metal between the spindle and the
            // rings. Different paint and crank lettering don't count.
            let forging: [V3] = crank.compactMap {
                guard (0.047...0.057).contains($0.x),
                      (0.034...0.067).contains(hypot($0.y,$0.z)) else { return nil }
                return V3($0.x,$0.y,$0.z)
            }
            XCTAssertFalse(forging.isEmpty,group.name)
            XCTAssertTrue(shapes.insert(forging).inserted,group.name)
            let smallRing = crank.contains {
                abs($0.x-0.042) < 0.0001 && (0.070...0.073).contains(hypot($0.y,$0.z))
            }
            XCTAssertEqual(smallRing,!group.single,group.name)
        }
    }

    func testBrakeCoolingSlotsAreOpenThroughBothFaces() {
        for radius: Float in [0.070,0.080,0.090] {
            var mesh = WorldMesh()
            BikeRunningGear.brakeTrack(&mesh,hub:.zero,radius:radius)
            // Project the rotor along its axle. Sample both the opening
            // and the land between openings, independently on each side.
            func covered(_ phase: Float, side: Float) -> Bool {
                let angle = phase*2*Float.pi/24
                let y = cos(angle)*(radius-0.007)
                let z = sin(angle)*(radius-0.007)
                func orient(_ a: WorldVertex, _ b: WorldVertex) -> Float {
                    (b.y-a.y)*(z-a.z) - (b.z-a.z)*(y-a.y)
                }
                let v = mesh.vertices
                for i in stride(from:0,to:v.count,by:3) {
                    let a = v[i], b = v[i+1], c = v[i+2]
                    guard a.x*side > 0, b.x*side > 0, c.x*side > 0 else { continue }
                    let u = orient(a,b), w = orient(b,c), t = orient(c,a)
                    if min(u,w,t) >= 0 || max(u,w,t) <= 0 { return true }
                }
                return false
            }
            for side: Float in [-1,1] {
                for i in 0..<24 {
                    XCTAssertFalse(covered(Float(i)+0.48,side:side))
                    XCTAssertTrue(covered(Float(i)+0.04,side:side))
                }
            }
        }
    }

    func testForkShouldersAndBladesClearStockAndGravelTyres() throws {
        for model in ClubBike.allCases {
            var kit = RiderKit.standard
            kit.select(model)
            for gravel in [false,true] {
                var options = ["forkColor":"#AF3C82"]
                if gravel {
                    options["tyres"] = "Maxxis Rambler"
                    options["fork"] = "Aero blade"
                }
                let build = try DesignCatalog.applying(options,to:kit)
                var mesh = WorldMesh()
                BikeMesh.append(to:&mesh,kit:build)
                let f = model.fit
                let half = (build.designerTyre?.width ?? model.tyre)*0.5
                let radius = f.wheelRadius
                let fork = mesh.vertices.filter { $0.rgb == 0xaf3c82 }
                XCTAssertFalse(fork.isEmpty)
                var narrowest: Float = .infinity
                for i in fork.indices {
                    let p = fork[i], q = fork[i%3 == 2 ? i-2 : i+1]
                    for j in 0...8 {
                        let t = Float(j)/8
                        let r = hypot(p.y+(q.y-p.y)*t-f.front.y,p.z+(q.z-p.z)*t-f.front.z)
                        if r <= radius && r >= radius-2*half {
                            narrowest = min(narrowest,abs(p.x+(q.x-p.x)*t))
                        }
                    }
                }
                XCTAssertTrue(narrowest.isFinite,model.name)
                XCTAssertGreaterThan(narrowest,half+0.001,model.name)
            }
        }
    }
}
