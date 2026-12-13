import Foundation
import simd

/// Five tightly packed floats matching SurveyVertex in the Metal shader.
/// Positions use the same local east, up, south frame as the GPX road.
struct PhotogrammetryVertex: Sendable {
    private let x, y, z, u, v: Float
    var position: V3 { V3(x,y,z) }
    var uv: SIMD2<Float> { SIMD2(u,v) }

    init(_ position: V3, _ uv: SIMD2<Float>) {
        (x,y,z) = (position.x,position.y,position.z)
        (u,v) = (uv.x,uv.y)
    }

    fileprivate var valid: Bool { x.isFinite && y.isFinite && z.isFinite && u.isFinite && v.isFinite }
}

/// One indexed triangle mesh with one opaque, tightly packed sRGB RGBA8
/// texture. UV (0,0) samples the top-left corner. Immutable identity lets
/// adjacent pages retain the same Metal buffers, texture and mip levels.
final class PhotogrammetrySurface: Sendable {
    let vertices: [PhotogrammetryVertex]
    let indices: [UInt32]
    let width, height: Int
    let rgba: Data

    init?(vertices: [PhotogrammetryVertex], indices: [UInt32], width: Int, height: Int, rgba: Data) {
        guard (1...4096).contains(width), (1...4096).contains(height), rgba.count == width*height*4,
              (3...6_000_000).contains(vertices.count), (3...6_000_000).contains(indices.count),
              indices.count.isMultiple(of:3), vertices.allSatisfy(\.valid),
              indices.allSatisfy({ Int($0) < vertices.count }) else { return nil }
        self.vertices = vertices
        self.indices = indices
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    /// Check the whole page before allocating any GPU memory. The pixel
    /// budget accommodates 32 2K atlases or eight 4K atlases before mipmaps.
    static func fits(_ page: [PhotogrammetrySurface]) -> Bool {
        guard (1...32).contains(page.count) else { return false }
        var vertices = 0, indices = 0, pixels = 0
        for mesh in page {
            vertices += mesh.vertices.count
            indices += mesh.indices.count
            pixels += mesh.width*mesh.height
        }
        return vertices <= 6_000_000 && indices <= 6_000_000 && pixels <= 128*1024*1024
    }
}
