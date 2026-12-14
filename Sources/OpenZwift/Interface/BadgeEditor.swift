import SwiftUI

struct BadgeMark: View {
    let decal: KitDecal
    var body: some View {
        Canvas { context,size in
            let side = size.width/32
            var path = Path()
            for i in decal.pixels.indices where decal.pixels[i] {
                path.addRect(CGRect(x:CGFloat(i%32)*side,y:CGFloat(i/32)*side,width:side,height:side))
            }
            context.fill(path,with:.foreground)
        }.aspectRatio(1,contentMode:.fit)
    }
}

struct BadgeEditor: View {
    let existing: [String]
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var work: [Bool]
    @State private var selected: String
    @State private var erasing = false
    @State private var failed = false
    @State private var last: (Int,Int)?
    init(value: String, kit: RiderKit, apply: @escaping (String) -> Void) {
        self.apply = apply
        existing = Array(Set(["frameLogo","jerseyLogo","sleeveLogo","helmetLogo"]
            .compactMap { kit.designValue($0) }.filter { KitDecal.unpack($0) != nil })).sorted()
        _work = State(initialValue: KitDecal.logo(value).pixels)
        _selected = State(initialValue: value)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Logo studio").font(.title2.bold())
                Spacer()
                Button("Import…") { chooseImage() }.buttonStyle(Press(small:true))
            }
            HStack(spacing:6) {
                ForEach(KitDecal.symbols,id:\.self) { mark in
                    Button { selected = mark; work = KitDecal.logo(mark).pixels } label: {
                        BadgeMark(decal:KitDecal.logo(mark)).frame(width:22,height:22)
                            .padding(6).tile(mark == selected)
                    }.buttonStyle(.plain).help(mark).accessibilityLabel(mark)
                }
            }
            if !existing.isEmpty {
                HStack {
                    Text("On this kit").font(.caption)
                    ForEach(existing,id:\.self) { mark in
                        Button { selected = mark; work = KitDecal.logo(mark).pixels } label: {
                            BadgeMark(decal:KitDecal.logo(mark)).frame(width:22,height:22)
                                .padding(6).tile(mark == selected)
                        }.buttonStyle(.plain).help("Reuse artwork")
                    }
                }
            }
            HStack(spacing:14) {
                Canvas { context,_ in
                    for i in work.indices {
                        let rect = CGRect(x:i%32*7,y:i/32*7,width:6,height:6)
                        context.fill(Path(rect),with:.color(work[i] ? .white : Color.white.opacity(0.09)))
                    }
                }.frame(width:224,height:224).background(Paint.ink).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { draw($0.location) }.onEnded { _ in last = nil })
                VStack(spacing:8) {
                    tool("pencil","Draw",!erasing) { erasing = false }
                    tool("eraser","Erase",erasing) { erasing = true }
                    tool("circle.lefthalf.filled","Invert") { selected = ""; work = work.map { !$0 } }
                    tool("trash","Clear") { selected = ""; work = Array(repeating:false,count:1024) }
                    Spacer()
                    BadgeMark(decal:KitDecal(width:32,pixels:work)).frame(width:54,height:54).foregroundStyle(Paint.mint)
                }.frame(width:76,height:224)
            }
            Text(failed ? "Try a transparent or high-contrast PNG or JPEG up to 16 MB." :
                 "Draw or import a 32 × 32 single-color mark. Transparent backgrounds work best.")
                .font(.caption).foregroundStyle(failed ? Paint.pink : Paint.dim).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(Press(small:true))
                Spacer()
                Button(work.contains(true) ? "Use logo" : "Remove logo") {
                    let graphic = selected.isEmpty ? KitDecal(width:32,pixels:work).packed : selected
                    apply(work.contains(true) ? graphic : "")
                    dismiss()
                }.buttonStyle(Press(accent:true,small:true))
            }
        }.padding(18).frame(width:355)
    }

    private func tool(_ icon: String,_ label: String,_ active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Label(label,systemImage:icon).font(.system(size:12)).frame(width:76,height:31).tile(active)
        }.buttonStyle(.plain)
    }

    private func draw(_ pt: CGPoint) {
        selected = ""
        let x = min(31,max(0,Int(pt.x/7))), y = min(31,max(0,Int(pt.y/7)))
        let (px,py) = last ?? (x,y)
        let steps = max(1,abs(px-x),abs(py-y))
        for i in 0...steps {
            let a = px+(x-px)*i/steps, b = py+(y-py)*i/steps
            work[b*32+a] = !erasing
        }
        last = (x,y)
    }

    private func chooseImage() {
        #if os(macOS)
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.png,.jpeg,.heic,.tiff]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        loadImage(url)
        #else
        iPadFiles.pick([.png, .jpeg, .heic, .tiff]) { loadImage($0[0]) }
        #endif
    }

    private func loadImage(_ url: URL) {
        do {
            work = try KitDecal.badge(from:url).pixels
            selected = ""
            failed = false
        } catch { failed = true }
    }
}
