import Foundation
import simd

extension RiderMesh {
    /// Locks curve from under the helmet rim onto the upper back. A single
    /// light-facing stripe running along each lock keeps dark hair legible.
    private func lock(_ m: inout WorldMesh,_ color: UInt32,_ centers: [V3],_ radii: [Float]) {
        var previous = [V3]()
        for (index,p) in centers.enumerated() {
            let tangent = centers[min(index+1,centers.count-1)] - centers[max(0,index-1)]
            let y = normalize(cross(tangent,east)), x = normalize(cross(y,tangent))
            let ring = (0..<8).map { j -> V3 in
                let angle = Float(j) * .pi / 4
                return p + (x*cos(angle) + y*(0.78*sin(angle))) * radii[index]
            }
            if index > 0 {
                for j in ring.indices {
                    let k = (j+1)%ring.count
                    let tint = j == 2 ? mix(color,pearl,0.11) : color
                    m.quad(previous[j],previous[k],ring[k],ring[j],tint,previous[j]-centers[index-1])
                }
            }
            previous = ring
        }
    }

    /// The hairline dips in front of the ear, rises over the temple and
    /// sweeps back below the helmet. Only the exposed part needs geometry.
    private func hairline(_ m: inout WorldMesh,_ tint: UInt32,crop: Bool) {
        let sections: [(Float,Float,Float)] = [
            (62,-57,32),(69,-51,12),(74,-42,-1),(76,-36,crop ? -13 : -27),
            (79,-22,crop ? -16 : -33),(81,-15,2),(81,0,9),(81,16,0),
            (80,21,-24),(78,30,-33),(76,39,-40),(73,49,-39),(68,58,-45),
            (61,68,-43),(54,77,-48),(46,84,-47),(37,89,-53),(29,92,-51),
            (21,95,-56),(14,96,-52),(7,97,-56),(0,97,-54)
        ]
        for sign: Float in [-1,1] {
            var previous = [V3]()
            for (i,s) in sections.enumerated() {
                let v = max(0,s.1)/97
                let drop = crop ? v*15 : 0
                // Follow the occipital curve to the nape, then turn the
                // short ends in toward the neck. Alternate the lay of locks.
                let taper = max(0,v-0.18)
                let inset: Float = crop ? 0.044 : 0.072
                let sweep = sign*taper*(i.isMultiple(of:2) ? 4 : 1)
                let bottom = V3(sign*s.0*(1-taper*inset),s.2+drop,s.1*(1-taper*inset))
                let mid = V3(sign*s.0+sweep,(s.2+drop)*0.64,s.1)
                let upper = V3(sign*s.0,max(9,s.2),s.1)
                let top = V3(sign*s.0,41-7*v,s.1)
                let ring = [bottom*V3(0.82,1,0.75),bottom,
                            mid*V3(1.035,1,1.065),upper*V3(1.046,1,1.1),top*V3(1.03,1,1.06)]
                if i > 0 {
                    for j in 1..<ring.count {
                        let shade = j == 1 || i%4 == 0
                        let color = shade ? mix(tint,ink,0.23) : i%4 == 2 ? mix(tint,pearl,0.065) : tint
                        let hint = V3(sign*s.0,-12,s.1)
                        m.quad(previous[j-1]*0.001,previous[j]*0.001,ring[j]*0.001,ring[j-1]*0.001,color,hint)
                    }
                }
                previous = ring
            }
        }
    }

    func hairstyle(_ m: inout WorldMesh,_ hair: UInt32) {
        let style = kit.designValue("hair")
        guard style != "Shaved" else { return }
        let shadow = mix(hair,ink,0.32), light = mix(hair,pearl,0.105)
        hairline(&m,hair,crop:style == "Crop")
        let root = V3(0,-0.038,0.084), tie = V3(0,-0.056,0.136)
        switch style {
        case "Curls":
            for j in -5...5 {
                let t = Float(j)*0.238
                let base = V3(0.079*sin(t),-0.032,0.095*cos(t))
                m.ball(base,V3(0.019,0.022,0.021),j%2 == 0 ? hair : shadow,n:7,rings:4)
                let tip = base+V3(0.007*sin(t),-0.022-0.006*cos(4*t),0.013*cos(t))
                m.ball(tip,V3(repeating:0.018),j%3 == 0 ? light : hair,n:7,rings:4)
                if j%2 == 1 || j%2 == -1 {
                    m.ball(tip+V3(0.008,-0.009,0.012),V3(repeating:0.013),shadow,n:6,rings:4)
                }
            }
        case "Bun":
            let center = tie+south*0.036
            m.tube(root,tie,0.026,shadow,n:10)
            m.tube(tie-south*0.014,tie,0.030,accent,n:12)
            m.ball(center,V3(0.050,0.045,0.044),hair,n:12,rings:7)
            var path = [V3]()
            for j in 0...16 {
                let t = Float(j) * .pi/8
                path.append(center+V3(0.043*sin(t),0.034*cos(t),sin(2*t)*0.015))
            }
            lock(&m,shadow,path,[Float](repeating:0.012,count:path.count))
        case "Long":
            for j in -4...4 {
                let x = Float(j)*0.018
                let w = Float(j%2)*0.008
                let tint = j%3 == 0 ? shadow : j%3 == 1 ? light : hair
                let side = abs(x)
                lock(&m,tint,[
                    V3(x,-0.027,0.086-side*0.6),V3(x*1.14,-0.051+w,0.119-side*0.46),
                    V3(x*1.28,-0.055+w,0.161-side*0.2),V3(x*1.33,-0.037+w,0.204),
                    V3(x*1.43,-0.044,0.242),V3(x*1.54,-0.072,0.282),
                    V3(x*1.77,-0.103+w,0.321-side*0.2),V3(x*1.83+w,-0.145+w,0.39-side*0.54)
                ],[0.018,0.021,0.023,0.022,0.022,0.019,0.014,0])
            }
        case "Braid", "Ponytail":
            m.tube(root,tie,0.022,hair,n:12)
            m.tube(tie-south*0.012,tie,0.024,accent,n:12,caps:true)
            if style == "Ponytail" {
                for j in -1...1 {
                    let a = Float(j)*0.024
                    lock(&m,j == 0 ? hair : shadow,[
                        tie+east*a*0.37,V3(a,-0.050,0.166),V3(a*1.1,-0.034,0.212),
                        V3(0.011+a,-0.048,0.253),V3(0.023+a,-0.080,0.294),
                        V3(0.036+a,-0.121,0.347),V3(0.055+a,-0.147,0.37+a)
                    ],[0.012,0.017,0.021,0.020,0.017,0.01,0])
                }
            } else {
                // Three interleaving strands, tapering into a second tie.
                for j in 0..<3 {
                    var path = [V3](), radii = [Float]()
                    for k in 0...20 {
                        let t = Float(k)/20, a = (5*t+Float(j)*2/3) * .pi
                        let r = 0.016-0.009*t
                        let y = sin(t * .pi)*0.035-0.050*t
                        path.append(tie+V3(cos(a)*r,y+sin(2*a)*r*0.49,t*0.201))
                        radii.append(r*0.85)
                    }
                    lock(&m,[hair,shadow,light][j],path,radii)
                }
                let end = tie+V3(0,-0.05,0.201)
                m.tube(end,end+V3(0,-0.008,0.008),0.015,accent,n:10,caps:true)
                lock(&m,hair,[end,end+V3(0,-0.018,0.022),end+V3(0.008,-0.044,0.042)],[0.012,0.015,0])
            }
        default: break
        }
    }
}
