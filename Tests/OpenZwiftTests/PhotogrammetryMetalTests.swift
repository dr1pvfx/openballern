import AppKit
import Metal
import XCTest
@testable import OpenZwift

final class PhotogrammetryMetalTests: XCTestCase {
    private typealias RGB = SIMD3<UInt8>
    private let size = 384

    // The two triangles intentionally have opposite winding. North is -Z.
    private func wall(_ z: Float, half: Float, side: Int = 1,
                      pixel: (Int,Int) -> RGB) throws -> PhotogrammetrySurface {
        let corners: [SIMD2<Float>] = [[0,0], [1,0], [1,1], [0,1]]
        let vertices = corners.map { uv in
            PhotogrammetryVertex(V3(1.48+(2*uv.x-1)*half,1.56+(1-2*uv.y)*half,z),uv)
        }
        var rgba = Data()
        for y in 0..<side {
            for x in 0..<side {
                let rgb = pixel(x,y)
                rgba.append(contentsOf:[rgb.x,rgb.y,rgb.z,255])
            }
        }
        return try XCTUnwrap(PhotogrammetrySurface(vertices:vertices,indices:[0,1,2,0,3,2],
                                                   width:side,height:side,rgba:rgba))
    }

    func testInvalidBuffersAreRejectedBeforeDrawing() throws {
        let surface = try wall(-3,half:2) { _,_ in RGB(140,90,30) }
        XCTAssertEqual(MemoryLayout<PhotogrammetryVertex>.stride,20)
        XCTAssertEqual(surface.vertices[1].uv,SIMD2(1,0))
        XCTAssertEqual(surface.vertices[1].position.z,-3)
        func invalid(_ indices: [UInt32], width: Int = 1, bytes: Int = 4,
                     vertex: PhotogrammetryVertex? = nil) -> Bool {
            var vertices = surface.vertices
            if let vertex { vertices[0] = vertex }
            return PhotogrammetrySurface(vertices:vertices,indices:indices,width:width,height:1,
                                         rgba:Data(count:bytes)) == nil
        }
        XCTAssertTrue(invalid([]))
        XCTAssertTrue(invalid([0,1,2,3]))
        XCTAssertTrue(invalid([0,1,4]))
        XCTAssertTrue(invalid([0,1,2],width:Int.max))
        XCTAssertTrue(invalid([0,1,2],width:4097,bytes:4097*4))
        XCTAssertTrue(invalid([0,1,2],bytes:3))
        XCTAssertTrue(invalid([0,1,2],vertex:.init(V3(.nan,0,0),.zero)))
        XCTAssertTrue(invalid([0,1,2],vertex:.init(.zero,SIMD2(.infinity,0))))
        XCTAssertTrue(PhotogrammetrySurface.fits(Array(repeating:surface,count:32)))
        XCTAssertFalse(PhotogrammetrySurface.fits(Array(repeating:surface,count:33)))
    }

    @MainActor private func scene() throws -> RideSceneView {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Requires Metal") }
        _ = NSApplication.shared
        let track = try RealTrack(name:"Flat north",coordinates:[
            GeoPoint(latitude:53.55,longitude:10,elevation:0),
            GeoPoint(latitude:53.555,longitude:10,elevation:0)])
        let view = RideSceneView(frame:NSRect(x:0,y:0,width:size,height:size))
        view.world = .real(track)
        view.update(distance:0,speed:8,cadence:70,grade:0)
        return view
    }

    @MainActor private func render(_ view: RideSceneView, _ surfaces: [PhotogrammetrySurface],
                                   fallback: Bool = false) throws -> [RGB] {
        var mesh = WorldMesh()
        if fallback {
            mesh.quad(V3(-30,30,3.8),V3(30,30,3.8),V3(30,-30,3.8),V3(-30,-30,3.8),0x00ff00,south)
        }
        mesh.photogrammetry = surfaces
        let track = try XCTUnwrap(view.world.track)
        view.scenery = RealScenerySnapshot(trackID:track.id,revision:(view.scenery?.revision ?? 0)+1,
                                          context:mesh,shadowStart:mesh.vertices.count,mapRoads:[],
                                          areaLabel:nil,description:"Fixture",partial:false,buildingCount:0)
        let cg = try XCTUnwrap(view.snapshot().cgImage(forProposedRect:nil,context:nil,hints:nil))
        let color = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
                                               space:color,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cg,in:CGRect(x:0,y:0,width:size,height:size))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        return stride(from:0,to:size*size*4,by:4).map { RGB(data[$0],data[$0+1],data[$0+2]) }
    }

    private func matches(_ a: RGB,_ b: RGB) -> Bool {
        (0..<3).allSatisfy { abs(Int(a[$0])-Int(b[$0])) <= 2 }
    }

    @MainActor func testInteriorUVsOnBothWindingsWithNoProceduralVertices() async throws {
        let view = try scene()
        view.cameraMode = 2
        let colors = [RGB(189,21,62), RGB(12,154,70), RGB(39,44,208), RGB(218,139,74)]
        let surface = try wall(-3,half:1.75,side:64) { x,y in
            // All four vertices sample black. The interior only has these
            // colors when Metal interpolates UVs and samples per fragment.
            if x < 4 || y < 4 || x >= 60 || y >= 60 { return .zero }
            return colors[(x/32)+2*(y/32)]
        }
        let pixels = try render(view,[surface])
        for (i,color) in colors.enumerated() {
            let pixel = pixels[(i/2*192+96)*size+(i%2*192+96)]
            XCTAssertTrue(matches(pixel,color),"Got \(pixel), expected \(color)")
        }
    }

    @MainActor func testMinificationAveragesFineTextureDetail() async throws {
        let view = try scene()
        view.cameraMode = 2
        let checker = try wall(-3,half:0.25,side:256) { x,y in
            (x+y).isMultiple(of:2) ? .zero : RGB(repeating:255)
        }
        let pixels = try render(view,[checker])
        // The 256px checker covers about 65px. Mip sampling should give
        // a uniform 50% linear-light gray (approximately 188 in sRGB).
        let center = (168..<192).flatMap { y in (180..<204).map { x in pixels[y*size+x] } }
        let shades = Set(center.map(\.x))
        XCTAssertTrue(center.allSatisfy { (180...195).contains($0.x) && $0.y == $0.x && $0.z == $0.x },
                      "Unexpected checkerboard intensities: \(shades.sorted())")
    }

    @MainActor func testScanSharesDepthWithRiderAndFallsBackAsOnePage() async throws {
        let view = try scene()
        let pink = RGB(235,22,191), blue = RGB(22,183,236)
        let front = try wall(3,half:25) { _,_ in blue }
        let rear = try wall(-6,half:25) { _,_ in pink }
        let original = try render(view,[])
        let behind = try render(view,[rear],fallback:true)
        let ahead = try render(view,[front,rear],fallback:true)
        // The middle band covers the rider above the road. A wall behind
        // preserves rider pixels; a wall in front must cover them entirely.
        var rider = 0, background = 0, obscured = 0
        for y in 158..<240 {
            for x in 130..<254 {
                let i = y*size+x
                if matches(behind[i],pink) { background += 1 }
                else if matches(behind[i],original[i]) { rider += 1 }
                if matches(ahead[i],blue) { obscured += 1 }
            }
        }
        XCTAssertGreaterThan(rider,100)
        XCTAssertGreaterThan(background,1000)
        XCTAssertEqual(obscured,82*124)
        let restored = try render(view,[rear],fallback:true)
        XCTAssertTrue(behind == restored)
        view.aerialPreview = true
        // A wall 55 m behind the bike is visible from the high preview,
        // but would sit behind the normal low-poly aerial camera.
        let wide = try wall(55,half:120) { _,_ in pink }
        let aerial = try render(view,[wide])
        XCTAssertTrue(matches(aerial[192*size+192],pink))
        view.aerialPreview = false
        let rejected = try render(view,Array(repeating:rear,count:33),fallback:true)
        let ordinary = try render(view,[],fallback:true)
        XCTAssertTrue(rejected == ordinary)
        XCTAssertGreaterThan(ordinary[192*size+192].y,150)
    }

    @MainActor func testDistantPhotoEdgesBlendWithTheHorizon() async throws {
        let view = try scene()
        view.cameraMode = 2
        var shades = [Int]()
        for z: Float in [-100,-300,-500] {
            let panel = try wall(z,half:200) { _,_ in .zero }
            let pixels = try render(view,[panel])
            shades.append(Int(pixels[142*size+192].y))
        }
        XCTAssertEqual(shades[0],0)
        XCTAssertGreaterThan(shades[1],40)
        XCTAssertGreaterThan(shades[2],shades[1]+40)
    }

    @MainActor func testPhotographedStreetShowsThroughOnlyInAerialPreview() async throws {
        let view = try scene()
        let corners: [V3] = [[-250,-1,-250], [250,-1,-250], [250,-1,250], [-250,-1,250]]
        let pavement = try XCTUnwrap(PhotogrammetrySurface(
            vertices:corners.map { PhotogrammetryVertex($0,.zero) },indices:[0,1,2,0,2,3],
            width:1,height:1,rgba:Data([255,0,255,255])))
        view.cameraMode = 2
        let riding = try render(view,[pavement])
        view.aerialPreview = true
        let aerial = try render(view,[pavement])
        view.aerialPreview = false
        let resumed = try render(view,[pavement])
        // Look down the lane. The magenta scan lies below the GPX road.
        XCTAssertGreaterThan(riding[280*size+192].y,50)
        XCTAssertLessThan(aerial[192*size+192].y,30)
        XCTAssertGreaterThan(aerial[192*size+192].x,225)
        XCTAssertTrue(riding == resumed)
    }
}
