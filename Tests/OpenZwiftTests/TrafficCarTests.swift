import XCTest
import simd
@testable import OpenZwift

final class TrafficCarTests: XCTestCase {
    func testAllBodiesStayWithinLaneWithFourLocalRollingWheels() {
        var plates = Set<String>()
        for body in TrafficCar.Body.allCases {
            let car = TrafficCar(body:body,paint:0xff7813)
            XCTAssertTrue(plates.insert(car.plate).inserted)
            let mesh = car.mesh()
            XCTAssertEqual(mesh.joint,4)
            XCTAssertEqual(mesh.vertices.count%3,0)
            XCTAssertLessThan(mesh.vertices.count,25_000)
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            XCTAssertEqual(Set(mesh.vertices.map { $0.normal.w }),[4,5,6,7,8])
            let shell = mesh.vertices.filter { $0.normal.w == 4 }
            XCTAssertTrue(shell.contains { $0.rgb == car.paint })
            XCTAssertTrue(shell.contains { $0.y < 0.03 })
            XCTAssertTrue(shell.allSatisfy { abs($0.x)<1.12 && $0.y>0 && $0.y<1.90 && abs($0.z)<2.30 })
            XCTAssertTrue(shell.contains { $0.z>1.8 && $0.rgb == 0xff514b })
            XCTAssertTrue(shell.contains { $0.z < -1.8 && $0.rgb == 0xe5faff })

            XCTAssertEqual(car.wheelCenters.count,4)
            for (i,p) in car.wheelCenters.enumerated() {
                XCTAssertEqual(p.y,car.radius)
                XCTAssertEqual(p.x<0,i.isMultiple(of:2))
                XCTAssertEqual(p.z<0,i<2)
                let wheel = mesh.vertices.filter { $0.normal.w == Int8(i+5) }
                let radius = wheel.map { hypot($0.y,$0.z) }.max() ?? 0
                XCTAssertEqual(radius,car.radius,accuracy:0.00001)
                XCTAssertTrue(wheel.allSatisfy { abs($0.x+p.x) <= 0.93 })
                for angle: Float in [0,0.3,1.14,3.8] {
                    let lowest = wheel.lazy.map { p.y + $0.y*cos(angle) - $0.z*sin(angle) }.min() ?? 1
                    XCTAssertEqual(lowest,0,accuracy:0.004)
                }
            }
        }
    }

    func testModelRotationCoversPassingAndParkedVehiclesWithoutRepeats() {
        var flow = TrafficFlow(seed:41)
        var passing: [TrafficCar.Body] = [], parked: [TrafficCar.Body] = [], scooters: [TrafficScooter] = []
        var lastParked = 0
        for _ in 0..<30000 {
            flow.advance(0.1,demo:true,moving:true,speed:10,meters:1)
            if let pass = flow.pass, pass.id > passing.count { passing.append(pass.car.body) }
            if let item = flow.parked, item.id > lastParked {
                lastParked = item.id
                switch item.kind {
                case .car(let car): parked.append(car.body)
                case .scooter(let model): scooters.append(model)
                }
            }
            if passing.count >= 2*TrafficCar.Body.allCases.count { break }
        }
        func check<T: CaseIterable & Hashable>(_ sequence: [T]) {
            let models = Set(T.allCases)
            XCTAssertGreaterThanOrEqual(sequence.count,models.count*2)
            XCTAssertFalse(zip(sequence,sequence.dropFirst()).contains { $0 == $1 })
            for i in stride(from:0,to:sequence.count,by:models.count) where i+models.count <= sequence.count {
                XCTAssertEqual(Set(sequence[i..<(i+models.count)]),models)
            }
        }
        check(passing)
        check(parked)
        check(scooters)
    }

    func testScootersHaveDifferentGeometryAndShareReachableGrips() throws {
        var shapes = Set<[V3]>()
        for model in TrafficScooter.allCases {
            let mesh = model.mesh()
            XCTAssertEqual(Set(mesh.vertices.map { $0.normal.w }),[4])
            let points = mesh.vertices.map { V3($0.x,$0.y,$0.z) }
            XCTAssertTrue(shapes.insert(points).inserted)
            XCTAssertEqual(try XCTUnwrap(points.map(\.y).min()),0,accuracy:0.001)
            XCTAssertTrue(points.allSatisfy { abs($0.x) < 0.35 && $0.y < 1.3 && abs($0.z) < 0.8 })
            XCTAssertTrue(points.contains { distance($0,V3(-0.31,1.21,-0.31)) < 0.031 })
            var item = ParkedTraffic(id:1,kind:.scooter(model),gap:0,speed:8)
            item.arm()
            let upright = item.joints(world:.azure,meters:100)[4]
            item.advance(0.7,speed:8,meters:5.6)
            let fallen = item.joints(world:.azure,meters:105.6)[4]
            XCTAssertLessThan(dot(upright.columns.1,fallen.columns.1),0.45)
            let local = upright.inverse * fallen
            let lowest = points.map { local.point($0).y }.min()
            XCTAssertEqual(try XCTUnwrap(lowest),0,accuracy:0.012)
        }
    }

    func testPaintChangesOnlyMaterials() {
        for body in TrafficCar.Body.allCases {
            let light = TrafficCar(body:body,paint:0xffffff)
            let dark = TrafficCar(body:body,paint:0x000000)
            let a = light.mesh().vertices, b = dark.mesh().vertices
            XCTAssertNotEqual(a.map(\.rgb),b.map(\.rgb))
            XCTAssertTrue(a.elementsEqual(b) {
                $0.x == $1.x && $0.y == $1.y && $0.z == $1.z && $0.normal == $1.normal
            })
        }
    }
}
