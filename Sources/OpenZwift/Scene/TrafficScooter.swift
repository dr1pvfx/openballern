import Foundation
import simd

/// All models share the grip position and tyre contact line so a push
/// connects at the same point and the scooter tips around its wheels.
enum TrafficScooter: CaseIterable, Hashable {
    case city, trail, cargo, seated

    private var tire: Float { self == .trail ? 0.058 : 0.035 }
    private var width: Float { self == .trail || self == .cargo ? 0.219 : 0.169 }

    // Roll onto the edge of the deck, then rest on the grip or cargo rack.
    var restingAngle: Float {
        let grip = atan2(1.181 - 0.095, 0.31 - width/2)
        return self == .cargo ? min(grip,atan2(0.472 - 0.095,0.195 - width/2)) : grip
    }

    func groundLift(tilt: Float) -> Float {
        let s = sin(tilt), c = cos(tilt)
        return max(tire*s, width/2*s - 0.095*c)
    }

    private var frame: UInt32 {
        switch self {
        case .city: return 0xaaff26
        case .trail: return 0xff5d19
        case .cargo: return 0xab74ff
        case .seated: return 0x16dfd2
        }
    }

    private var radius: Float {
        switch self {
        case .city: return 0.125
        case .trail: return 0.159
        case .cargo: return 0.139
        case .seated: return 0.194
        }
    }

    func mesh() -> WorldMesh {
        var m = WorldMesh()
        m.joint = 4
        let rubber: UInt32 = 0x18202d, alloy: UInt32 = 0xb9c9d2
        let r = radius
        let halfBase = r + (self == .cargo ? 0.43 : 0.335)
        let deck = halfBase-r
        let front = V3(0,2*r+0.07,-halfBase+0.03)
        let bar = V3(0,1.21,-0.31)
        let wide = self == .trail
        for z in [-halfBase,halfBase] {
            let hub = V3(0,r,z)
            m.tube(hub-east*tire,hub+east*tire,r,rubber,n:20,caps:true)
            let rim = east*(tire+0.002)
            m.tube(hub-rim,hub+rim,r*0.71,wide ? frame : alloy,n:20,caps:true)
            m.tube(hub-rim*1.05,hub+rim*1.05,r*0.55,rubber,n:16,caps:true)
            for side: Float in [-1,1] {
                let offset = east*side*(tire+0.014)
                let mount = z < 0 ? front : V3(0,0.154,deck-0.045)
                m.tube(hub+offset,mount+offset,wide ? 0.031 : 0.022,frame)
                m.tube(hub+offset-east*0.03,hub+offset+east*0.03,0.023,alloy,caps:true)
            }
        }
        m.box(V3(0,0.134,0),V3(width,0.078,2*deck),rubber)
        m.box(V3(0,0.175,0),V3(width+0.009,0.019,2*deck),frame)
        m.box(V3(0,0.188,0),V3(width-0.03,0.009,2*deck-0.04),rubber)
        m.tube(V3(0,0.155,-deck+0.085),front,0.05,rubber)
        m.tube(front-east*0.085,front+east*0.085,0.042,rubber,caps:true)
        if wide {
            // Twin suspension legs, fork bridge and serrated foot rails.
            for x: Float in [-0.069,0.069] {
                let a = front+east*x, b = bar+east*x
                m.tube(a,b,0.029,frame,n:8)
                m.tube(a,a+(b-a)*0.27,0.039,rubber,n:8)
                m.tube(a+(b-a)*0.27,a+(b-a)*0.44,0.031,alloy,n:8)
                for j in -5...5 { m.box(V3(x,0.195,Float(j)*0.052),V3(0.06,0.01,0.019),frame) }
            }
            m.box(front+(bar-front)*0.6,V3(0.19,0.056,0.065),rubber)
        } else {
            m.tube(front,bar,0.041,frame,n:10)
            m.tube(front,front+(bar-front)*0.17,0.051,rubber)
        }
        m.tube(bar-east*0.3,bar+east*0.3,0.018,alloy)
        for side: Float in [-1,1] {
            m.tube(bar+east*side*0.16,bar+east*side*0.31,0.029,rubber,n:8,caps:true)
        }
        m.box(bar,V3(0.125,0.083,0.14),rubber)
        m.box(bar+up*0.043,V3(0.076,0.005,0.089),0x51d9f9)
        m.box(bar-south*0.074,V3(0.091,0.052,0.014),0xf3ffff)
        m.tube(V3(-0.07,0.14,0.18),V3(-0.19,0.012,0.26),0.013,alloy)
        let fender = V3(0,2*r+0.026,halfBase)
        m.box(fender,V3(2*tire+0.035,0.035,2*r+0.02),rubber)
        m.box(fender+south*(r+0.012),V3(0.089,0.031,0.015),0xff2e36)
        for side: Float in [-1,1] {
            let axle = V3(side*(tire+0.012),r,halfBase)
            m.tube(axle,fender+east*axle.x,0.012,alloy)
        }
        switch self {
        case .cargo:
            // Rear delivery crate with an open top and reflective band.
            let rack = V3(0,0.49,halfBase-0.048)
            m.box(rack,V3(0.39,0.036,0.37),rubber)
            for side: Float in [-1,1] {
                m.tube(V3(side*0.072,0.16,deck-0.082),rack+east*side*0.14,0.023,alloy)
                m.box(rack+V3(side*0.18,0.14,0),V3(0.025,0.27,0.36),frame)
                m.box(rack+V3(0,0.14,side*0.17),V3(0.35,0.27,0.02),frame)
                m.box(rack+V3(0,0.16,side*0.183),V3(0.33,0.052,0.009),0xffd953)
                m.box(rack+V3(0,0.27,side*0.17),V3(0.39,0.025,0.04),rubber)
            }
        case .seated:
            let saddle = V3(0,0.784,0.212)
            m.tube(V3(0,0.17,0.118),saddle,0.035,alloy,n:10)
            m.tube(V3(0,0.17,0.118),V3(0,0.53,0.173),0.051,frame,n:10)
            m.ball(saddle,V3(0.14,0.064,0.176),rubber,n:12,rings:6)
            m.ball(saddle+up*0.024,V3(0.134,0.05,0.168),0xa85932,n:12,rings:5)
            m.tube(front+up*0.032,V3(0,0.51,0.17),0.034,frame,n:10)
        case .city,.trail: break
        }
        return m
    }
}
