import Foundation
import simd

extension RiderMesh {
    func jerseyArt(_ m: inout WorldMesh, _ body: [Ring]) {
        // u is angular distance from the centre of the back.
        func point(_ u: Float, _ y: Float, _ lift: Float = 2) -> V3 {
            let i = body.firstIndex { $0.y >= y } ?? body.count-1
            let a = body[max(0,i-1)], b = body[i]
            let f = (y-a.y)/max(b.y-a.y,1)
            let x = sin(u), z = cos(u)
            var surface = a.surface(x,z)*(1-f)+b.surface(x,z)*f
            surface.y *= size.jerseyScale
            return surface+V3(x,0,z)*(lift*0.001)
        }
        func panel(_ left: Float, _ right: Float, _ base: Float, _ top: Float, _ tint: UInt32,
                   lift: Float = 2, slope: (Float) -> Float = { _ in 0 }) {
            let h = max(1,Int(ceil((top-base)/28)))
            let w = max(1,Int(ceil((right-left)/0.106)))
            for j in 0..<w {
                let u = left+(right-left)*Float(j)/Float(w)
                let v = left+(right-left)*Float(j+1)/Float(w)
                let l = slope(u), r = slope(v)
                for k in 0..<h {
                    let y = base+(top-base)*Float(k)/Float(h)
                    let z = base+(top-base)*Float(k+1)/Float(h)
                    m.quad(point(u,y+l,lift),point(v,y+r,lift),point(v,z+r,lift),point(u,z+l,lift),
                           tint,V3(sin(u),0,cos(u)))
                }
            }
        }
        let accent = self.accent, trim = self.trim
        if let style = kit.designValue("jerseyPattern") {
            for center: Float in [0,.pi] {
                let left = center - 1.53, right = center + 1.53
                switch style {
                case "Divide":
                    panel(center,right,112,565,trim)
                    panel(center-0.09,center+0.07,112,573,accent,lift:3.5)
                case "Prism":
                    // Layered folded ribbons with a sharp change of direction.
                    for (offset, base) in [(Float(-0.49),Float(445)),(0.54,367)] {
                        let corner = center + offset
                        let lift: Float = offset < 0 ? 2 : 3.5
                        panel(left,right,base-56,base+32,trim,lift:lift) { -abs($0-corner)*95 }
                        panel(left,right,base+32,base+53,accent,lift:lift) { -abs($0-corner)*95 }
                    }
                    panel(left,right,511,543,accent,lift:3.8) { -abs($0-center)*93 }
                case "Pulse":
                    for i in 0..<5 {
                        let y = 206 + Float(i)*62
                        panel(left,right,y,y+29,i == 2 ? accent : trim) { u in
                            let phase = (u-center)*3.2 + Float(i)*0.43
                            return sin(phase)*46 + cos(phase*2)*16
                        }
                    }
                case "Raceway":
                    for sign: Float in [-1,1] {
                        let u = center + sign*0.99
                        panel(u-0.15,u+0.15,112,564,trim)
                        panel(u-0.035,u+0.035,112,564,accent,lift:3.6)
                    }
                case "Sunrise":
                    // Each strip follows the hemisphere of the setting sun.
                    for i in -5...5 {
                        let t = Float(i)/5.5
                        let half = 1.02*sqrt(1-t*t)
                        let y = 384 + Float(i)*27
                        let color = mix(trim,accent,(t+1)*0.5)
                        panel(center-half,center+half,y,y+20,color)
                    }
                    panel(left,right,214,224,accent)
                    panel(left,right,183,202,trim)
                case "Dots":
                    for row in 0..<6 {
                        for column in 0..<6 {
                            let u = center + Float(column)*0.47 - 1.28 + Float(row%2)*0.23
                            let y = 157 + Float(row)*72
                            let shade = (row+column)%4 == 0 ? accent : trim
                            for j in 0..<12 {
                                func edge(_ k: Int) -> V3 {
                                    let t = Float(k) * .pi / 6
                                    return point(u+0.14*cos(t),y+22*sin(t),2.6)
                                }
                                m.face(point(u,y,2.6),edge(j),edge(j+1),shade,V3(sin(u),0,cos(u)))
                            }
                        }
                    }
                default: break
                }
            }
        } else {
            switch kit.pattern {
            case .ascent:
                for y: Float in [383,455] {
                    panel(-0.63,0.63,y,y+44,trim,lift:3.2) { -abs($0)*85 }
                }
            case .cycling1991:
                Cycling1991.jersey(&m, green: trim, point: point)
            case .solid: break
            case .sash:
                panel(-1.7,1.7,342,424,trim) { $0*79 }
                panel(-1.7,1.7,438,448,trim) { $0*79 }
            case .signal:
                for i in 0...2 {
                    let y = 321+Float(i)*55
                    panel(-1.6,1.6,y,y+Float(i+1)*13,trim)
                }
            case .checkers:
                for row in 0..<4 {
                    for c in -5..<5 where (row+c)%2 == 0 {
                        let x = Float(c)*0.28, y = 300+Float(row)*47
                        panel(x,x+0.28,y,y+47,trim)
                    }
                }
            case .summit:
                for k: Float in [-0.73,0,0.73] {
                    let y: Float = k == 0 ? 476 : 421
                    panel(k-0.48,k+0.48,y,y+46,trim) { -abs($0-k)*195 }
                }
            }
        }

        for side: Float in [-1,1] {
            let seam = side*Float.pi/2
            switch kit.designValue("sideStyle") {
            case "Piping": panel(seam-0.04,seam+0.04,99,548,accent,lift:4)
            case "Panels":
                panel(seam-0.29,seam+0.29,99,544,shorts,lift:4)
                panel(seam-0.036,seam+0.036,99,544,accent,lift:5)
            case "Ribs":
                for j in -2...2 {
                    let x = seam + Float(j)*0.125
                    panel(x-0.038,x+0.038,105,528,j == 0 ? accent : trim,lift:4)
                }
            default: break
            }
        }
        let pockets: Int
        switch kit.designValue("pocketStyle") {
        case "Twin": pockets = 2
        case "Single": pockets = 1
        case "None": pockets = 0
        default: pockets = 3
        }
        if pockets > 0 {
            let step = 1.98 / Float(pockets)
            let fabric = kit.designRGB("pocketColor") ?? jersey
            for i in 0..<pockets {
                let left = -0.99 + step * Float(i)
                panel(left+0.02,left+step-0.02,116,242,fabric,lift:6)
                panel(left+0.02,left+step-0.02,238,245,trim,lift:8)
                panel(left+0.01,left+0.03,119,237,shorts,lift:7)
            }
            panel(-0.19,0.19,139,152,kit.designRGB("accentColor") ?? trim,lift:8)
        }
        let vNeck = kit.designValue("collarStyle") == "V-neck"
        if vNeck {
            let band = kit.designRGB("collarColor") ?? trim
            panel(.pi-0.55,.pi+0.55,552,568,band,lift:5) { abs($0 - .pi)*100 }
        }
        let zipper = kit.designValue("zipStyle")
        if zipper != "Hidden" {
            let low: Float = zipper == "Quarter" ? 478 : zipper == "Half" ? 335 : 107
            let high: Float = vNeck ? 552 : 603
            let zipColor = kit.designRGB("zipColor") ?? ink
            let zipLift: Float = kit.designValue("jerseyPattern") == nil ? 1.4 : 4.8
            // Stitch the sides down into the cloth. Without a return at
            // each edge a raised zipper can read as a floating line in profile.
            let stations = [low] + body.map(\.y).filter { $0 > low && $0 < high } + [high]
            for (a,b) in zip(stations,stations.dropFirst()) {
                let left = Float.pi - 0.020, right = Float.pi + 0.020
                m.quad(point(left,a,zipLift),point(right,a,zipLift),
                       point(right,b,zipLift),point(left,b,zipLift),zipColor,-south)
                for u in [left,right] {
                    m.quad(point(u,a,0),point(u,a,zipLift),point(u,b,zipLift),point(u,b,0),
                           zipColor,u == left ? east : -east)
                }
            }
            m.tube(point(.pi,high-8,6),point(.pi,high-29,9),0.004,pearl,caps:true)
        }

        // Two independent prints follow the cloth. As u increases, screen
        // right is +X on the back and -X on the chest.
        let placement = kit.designValue("printPlacement")
        let name = kit.designValue("jerseyName")
        let number = kit.designValue("jerseyNumber").map(KitDecal.text)
        let logo = kit.designValue("jerseyLogo").map(KitDecal.logo)
        for chest in [false,true] {
            if chest ? placement == "Back" : placement == "Chest" { continue }
            let word = (chest ? kit.designValue("chestName") ?? name : name).map(KitDecal.text)
            guard word != nil || number != nil || logo != nil else { continue }
            let center: Float = chest ? .pi : 0
            let normal = chest ? -south : south
            let backing = kit.designValue("printPanel")
            let inkColor = kit.designRGB("printColor") ?? (backing == "Light" ? ink : pearl)
            let main = number != nil || logo != nil
            let titleY: Float = main ? 506 : 447
            if backing != "None", backing != nil || word != nil || number != nil {
                let fill = backing == "Dark" ? ink : backing == "Light" ? pearl : contrast(inkColor)
                let low: Float = main ? 278 : titleY-49
                let high: Float = word == nil ? 510 : titleY+46
                panel(center-0.90,center+0.90,low,high,fill,lift:8)
                panel(center-0.90,center+0.90,low,low+10,accent,lift:9)
            }
            func stamp(_ design: KitDecal, x: Float, y: Float, w: Float, h: Float) {
                design.draw(&m,color:inkColor,maxWidth:w,maxHeight:h,normal:normal) { dx, dy in
                    point(center+(x+dx)/0.172,y+dy*1000,11)
                }
            }
            if let word { stamp(word,x:0,y:titleY,w:0.272,h:main ? 0.055 : 0.073) }
            let y: Float = word == nil ? 400 : 376
            if let logo {
                if number == nil && word == nil && backing == nil {
                    // A one-cell keyline separates a freestanding crest from
                    // any highlights in the pattern below it.
                    var outline = logo.pixels
                    for index in logo.pixels.indices where logo.pixels[index] {
                        let x = index%logo.width
                        if x > 0 { outline[index-1] = true }
                        if x+1 < logo.width { outline[index+1] = true }
                        if index >= logo.width { outline[index-logo.width] = true }
                        if index+logo.width < outline.count { outline[index+logo.width] = true }
                    }
                    KitDecal(width:logo.width,pixels:outline).draw(&m,color:contrast(inkColor),
                            maxWidth:0.172,maxHeight:0.152,normal:normal) { dx, dy in
                        point(center+dx/0.172,y+dy*1000,8.5)
                    }
                }
                stamp(logo,x:number == nil ? 0 : -0.088,y:y,w:number == nil ? 0.172 : 0.094,h:0.152)
            }
            if let number {
                stamp(number,x:logo == nil ? 0 : 0.054,y:y,w:logo == nil ? 0.247 : 0.161,h:0.144)
            }
        }
    }
}
