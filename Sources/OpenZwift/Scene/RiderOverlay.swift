import Foundation
import simd

/// Use the same camera and articulated pose for the helmet label and the
/// clickable rider. Hiding a label to avoid overlap must not disable the rider.
struct RiderOverlay {
    struct Tag: Identifiable {
        let id, name: String
        let color: UInt32
        let point: CGPoint
    }
    struct Target: Identifiable {
        let id, name: String
        let frame: CGRect
        let depth: Float
    }
    var tags = [Tag]()
    var targets = [Target]()

    init() {}

    init(riders: [RenderedRider], projection: simd_float4x4, size: CGSize,
         workout: Bool, showNames: Bool, videoIDs: Set<String>) {
        let viewport = CGRect(origin: .zero, size: size)
        func screen(_ p: SIMD4<Float>) -> CGPoint? {
            guard p.w > 0.1 else { return nil }
            let point = CGPoint(x: CGFloat(1 + p.x / p.w) * size.width / 2,
                                y: CGFloat(1 - p.y / p.w) * size.height / 2)
            return point.x.isFinite && point.y.isFinite ? point : nil
        }

        // Reserve label space for cameras first. Hit testing uses depth instead.
        var frames = [CGRect]()
        let ordered = riders.indices.sorted {
            let lhs = riders[$0].pose, rhs = riders[$1].pose
            let a = videoIDs.contains(lhs.id), b = videoIDs.contains(rhs.id)
            return a == b ? lhs.gap < rhs.gap : a
        }
        for i in ordered {
            let rider = riders[i].pose
            // Four scenery slots precede the cyclist's joints in PackPose.
            let joints = riders[i].joints
            let head = joints[4 + 11].columns.3
            let clip = projection * head
            guard let helmet = screen(clip) else { continue }
            var box = CGRect(origin: helmet, size: .zero)
            // Wheel hubs, shoes, shoulders and hips, including lateral lean.
            for index in [2, 3, 7, 10, 12, 15, 22] {
                if let p = screen(projection * joints[4 + index].columns.3) {
                    box = box.union(CGRect(origin: p, size: .zero))
                }
            }
            let padding = min(24, max(5, box.height * 0.12))
            let hit = box.insetBy(dx: -max(padding, (24 - box.width) / 2),
                                  dy: -max(padding, (24 - box.height) / 2)).intersection(viewport)
            if !hit.isEmpty {
                targets.append(Target(id: rider.id, name: rider.name, frame: hit, depth: clip.w))
            }

            let video = videoIDs.contains(rider.id)
            guard tags.count < 4, video || (showNames && (0.5...38).contains(rider.gap)),
                  var point = screen(projection * (head + SIMD4<Float>(0, 0.21, 0, 0))) else { continue }
            let height: CGFloat = video ? 78 : 27
            point.y -= height / 2
            let frame = CGRect(x: point.x - 65, y: point.y - height / 2, width: 130, height: height)
            guard point.x >= 310, point.x <= size.width - 310,
                  frame.minY >= (workout ? 232 : 112), point.y <= size.height * 0.68,
                  !frames.contains(where: { $0.intersects(frame) }) else { continue }
            frames.append(frame)
            tags.append(Tag(id: rider.id, name: rider.name, color: rider.color, point: point))
        }
        targets.sort { $0.depth > $1.depth }
    }
}
