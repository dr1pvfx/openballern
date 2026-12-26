import SwiftUI

struct GrandPrixPicker: View {
    let current: RideWorld
    let cursor: RideWorld?
    let filtered: (([RideWorld]?) -> Void)?
    let select: (RideWorld) -> Void
    @State private var query = ""
    @State private var era = 0

    private var results: [RideWorld] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        var choices = RideWorld.RouteGroup.grandPrix.routes.filter { world in
            guard let c = world.circuit else { return false }
            if era == 1 && c.year != 2026 || era == 2 && (c.year == 2026 || c.ring != nil) { return false }
            return c.matches(term)
        }
        if let i = choices.firstIndex(where:{ $0.circuit?.ring != nil }) {
            choices.insert(choices.remove(at:i),at:0)
        }
        return choices
    }

    var body: some View {
        let worlds = results
        VStack(spacing:8) {
            HStack(spacing:10) {
                Image(systemName:"magnifyingglass").foregroundStyle(Paint.dim)
                TextField("Circuit, country or season",text:$query).textFieldStyle(.roundedBorder)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
                Picker("Seasons",selection:$era) {
                    Text("All").tag(0)
                    Text("2026").tag(1)
                    Text("Historic").tag(2)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:230)
                Text("\(worlds.count) layouts").font(.caption.monospacedDigit()).foregroundStyle(Paint.dim)
            }
            ScrollViewReader { reader in
                ScrollView {
                    if worlds.isEmpty {
                        Button("Show all circuits") { query = ""; era = 0 }.padding(30)
                    }
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:10) {
                        ForEach(worlds) { world in
                            if let circuit = world.circuit {
                                card(world,circuit).id(world.id)
                            }
                        }
                    }.padding(3)
                }
                .onAppear {
                    filtered?(worlds)
                    reader.scrollTo((cursor ?? current).id,anchor:.center)
                }
                .onChange(of:cursor) { _,next in
                    if let next { reader.scrollTo(next.id,anchor:.center) }
                }
                .onChange(of:worlds) { _,next in
                    filtered?(next)
                    if let first = next.first { reader.scrollTo(first.id,anchor:.top) }
                }
                .onDisappear { filtered?(nil) }
            }
            HStack(spacing:6) {
                Link("Layouts · julesr0y CC BY 4.0",destination:URL(string:"https://github.com/julesr0y/f1-circuits-svg")!)
                Link("F1DB CC BY",destination:URL(string:"https://github.com/f1db/f1db")!)
                Link("bacinger",destination:URL(string:"https://github.com/bacinger/f1-circuits")!)
                Link("© OpenStreetMap contributors (ODbL)",destination:URL(string:"https://www.openstreetmap.org/copyright")!)
                Link("Mapzen",destination:URL(string:"https://github.com/tilezen/joerd/blob/master/docs/attribution.md")!)
            }.font(.caption2).lineLimit(1).minimumScaleFactor(0.7).tint(Paint.dim)
        }
    }

    private func card(_ world: RideWorld,_ c: GrandPrix) -> some View {
        let chosen = current == world
        return Button { select(world) } label: {
            VStack(alignment:.leading,spacing:4) {
                ZStack(alignment:.topTrailing) {
                    if let image = WorldPicker.pictures[world] {
                        Image(nsImage:image).resizable().scaledToFit()
                            .frame(maxWidth:.infinity).frame(height:78)
                    }
                    if chosen {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(Paint.orange).padding(5)
                    }
                }
                Text(c.layout.name).font(.system(size:15,weight:.bold,design:.rounded))
                Text(c.layout.country+" · "+c.subtitle.replacingOccurrences(of:",",with:", "))
                    .foregroundStyle(Paint.dim)
                HStack {
                    Text(world.distanceLabel).monospacedDigit()
                    Spacer()
                    if c.night { Image(systemName:"moon.stars.fill") }
                    Label("\(world.ascent) m",systemImage:"mountain.2.fill")
                }.foregroundStyle(RiderKit.color(c.accent))
            }
            .font(.system(size:12,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.66)
            .padding(9).background(Color(red:0.055,green:0.094,blue:0.137))
            .clipShape(RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(chosen ? Paint.orange : Paint.line,lineWidth:chosen ? 2 : 1))
        }.buttonStyle(.plain).rideCursor(cursor == world)
            .accessibilityLabel("\(world.name), \(c.layout.country), \(world.distanceLabel)")
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// Keep a north-up map available everywhere that uses route artwork,
    /// including the calendar, without shipping hundreds of image assets.
    static func diagram(_ c: GrandPrix) -> NSImage? {
        let w = 360, h = 162
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let path = CGMutablePath()
        let points = c.layout.points.map { c.diagram.project($0[0],$0[1]) }
        path.addLines(between:points)
        path.closeSubpath()
        ctx.translateBy(x:0,y:162)
        ctx.scaleBy(x:1,y:-1)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(red:0.15,green:0.22,blue:0.27,alpha:1)
        ctx.setLineWidth(13)
        ctx.addPath(path)
        ctx.strokePath()
        let rgb = c.accent
        ctx.setStrokeColor(red:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        ctx.setLineWidth(6)
        ctx.addPath(path)
        ctx.strokePath()
        let p = points[0]
        ctx.setFillColor(red:1,green:1,blue:1,alpha:1)
        ctx.fillEllipse(in:CGRect(x:p.x-7,y:p.y-7,width:14,height:14))
        guard let image = ctx.makeImage() else { return nil }
        #if os(iOS)
        return UIImage(cgImage:image)
        #else
        return NSImage(cgImage:image,size:NSSize(width:w,height:h))
        #endif
    }
}
