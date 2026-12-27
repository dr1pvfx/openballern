import SwiftUI

extension DesignField {
    /// Keep cosmetic options separate even when they share a page with equipment.
    var rideEffect: String? {
        switch key {
        case "build", "physique":
            "Build changes your silhouette and estimated drag. Set your weight separately in Body."
        case "bars":
            "Auto position uses Upright for flat bars, Aero for TT extensions and Hoods otherwise. Select a fixed position under Speed."
        case "wheels", "frontWheel", "rearWheel":
            "Rim depth and wheel design affect weight, acceleration and estimated drag. Deeper rims usually add weight and reduce drag."
        case "tyres":
            "Tyre width and tread affect weight and rolling resistance. Compare Crr on your chosen road surface."
        case "spokes":
            "Spoke count changes the mass and rotational inertia of spoked wheels. Solid and bladed wheels use their own construction."
        case "fork":
            "Suspension adds weight to the loaded bike. The other fork styles change the appearance."
        case "bag":
            "Luggage adds to your loaded bike weight. Panniers carry the heaviest load."
        case "bottles":
            "Single and Double include filled bottles. Empty cages add no weight in the model."
        case "guards":
            "Full guards add more weight than clip-ons. Use Cosmetics to change only the look."
        case "computer", "lights":
            "Fitting this accessory adds to the loaded bike weight. Choose None to remove it."
        case "cigarette":
            "The joint adds 10 virtual watts while pedalling outside tests and sprint zones. Recorded power stays unchanged."
        default: nil
        }
    }
}

struct DesignRow: View {
    let field: DesignField
    @Binding var kit: RiderKit
    let level: Int
    @State private var showLogo = false
    @State private var editHex = false
    @State private var hex = ""
    private var value: String {
        field.read?(kit) ?? kit.designOverrideValue(field.key) ?? ""
    }
    private var bikeField: Bool {
        DesignCatalog.base[2].contains { $0.key == field.key } ||
        DesignCatalog.buildFields.contains { $0.key == field.key }
    }
    private func apply(_ value: String) {
        if let result = try? DesignCatalog.applying([field.key:value],to:kit) { kit = result }
    }
    private var rgb: UInt32 {
        if let color = kit.designRGB(field.key) { return color }
        switch field.key {
        case "frameColor": return kit.paintRGB
        case "jerseyColor","sleeveColor": return kit.jerseyRGB
        case "helmetColor": return kit.helmet.rgb
        case "skinColor": return kit.skin.rgb
        case "socksColor": return kit.socks.rgb
        case "shortsColor": return kit.shorts.rgb
        default: return field.sample
        }
    }

    var body: some View {
        HStack(spacing:8) {
            HStack(spacing:6) {
                Circle().fill(value.isEmpty ? Paint.line : Paint.mint).frame(width:5,height:5)
                Text(rowLabel).font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.82)
            }.frame(width:113,alignment:.leading)
                .help(hint)
            Spacer(minLength:0)
            switch field.kind {
            case .choice: choice
            case .text:
                if field.key == MeasuredBuild.field, let build = kit.measuredBuild {
                    Text(build.summary).font(.system(size: 12, weight: .semibold)).foregroundStyle(Paint.mint)
                        .help(hint)
                } else {
                    TextField("Add text",text:Binding(get:{ value },set:{ apply(String($0.prefix(DesignCatalog.textLimit))) }))
                        .fieldStyle().font(.system(size:14,weight:.semibold)).accessibilityLabel(field.label)
                }
            case .color: color
            case .logo:
                Button { showLogo = true } label: {
                    HStack {
                        if !value.isEmpty { BadgeMark(decal:KitDecal.logo(value)).frame(width:24,height:24) }
                        Text(value.isEmpty ? "Add logo" : value.hasPrefix("mask:") ? "My artwork" : value)
                        Spacer()
                        Image(systemName:"pencil.and.outline").foregroundStyle(Paint.dim)
                    }.padding(.horizontal,12).frame(height:37).tile()
                }.buttonStyle(.plain)
                    .sheet(isPresented:$showLogo) { BadgeEditor(value:value,kit:kit,apply:apply) }
            }
            Button { apply("") } label: {
                Image(systemName:"arrow.counterclockwise").font(.system(size:12,weight:.medium))
                    .foregroundStyle(Paint.dim).frame(width:20,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(value.isEmpty).opacity(value.isEmpty ? 0.3 : 1)
                .help("Reset " + rowLabel.lowercased()).accessibilityLabel("Reset " + rowLabel)
        }.frame(minHeight:57)
    }

    private var rowLabel: String {
        field.key == MeasuredBuild.field && kit.measuredBuild != nil ? "Bike fit" : field.label
    }

    private var hint: String {
        if field.key == MeasuredBuild.field, kit.measuredBuild != nil {
            return "This build uses measured dimensions in place of a top tube decal. Reset to remove all three measurements."
        }
        if field.key == "tyres" {
            if let build = kit.measuredBuild {
                return "Measured tyres default to smooth tread. Choose a tyre to change the tread and sidewall at \(build.tyreMM) mm. Reset Bike fit under Decals to use the catalogue width."
            }
            return "Tyre width and tread affect wheel weight. Check Speed model for the rolling resistance used on your chosen surface."
        }
        if let build = kit.measuredBuild {
            switch field.key {
            case "crankset":
                return "Choose the crank design. Length stays at \(build.crankMM) mm. Reset Bike fit under Decals to use stock length."
            case "wheels", "frontWheel", "rearWheel", "spokes", "fork", "bag", "bottles", "guards", "computer", "lights":
                return "The measured \(build.kg.formatted()) kg includes all equipment. Reset Bike fit under Decals to estimate weight from parts."
            default: break
            }
        }
        return field.rideEffect ?? (field.group == "Drive"
            ? "Changes drivetrain appearance. The bike model determines transmission loss and trainer settings control shifting."
            : "Appearance only. This leaves weight, drag and rolling resistance unchanged.")
    }

    private func title(_ text: String) -> String {
        if text.isEmpty { return kit.designValue(field.key) ?? "Default" }
        if field.key == "bike", let item = RiderKit.Frame(rawValue:text) { return item.name }
        return field.read == nil ? text : text.capitalized
    }

    private var selectionTitle: String {
        if value.isEmpty, let build = kit.measuredBuild {
            if field.key == "tyres" { return "Smooth · \(build.tyreMM) mm" }
            if field.key == "crankset" { return "Measured · \(build.crankMM) mm" }
        }
        return title(value)
    }

    private var choice: some View {
        Menu {
            Button("Default") { apply("") }
            Divider()
            ForEach(field.options,id:\.self) { item in
                let required = bikeField ? kit.partLevel(field, value: item) : field.levels[item] ?? 1
                let name = title(item)+(required > level ? "  ·  Level \(required)" : "")
                Button { apply(item) } label: {
                    if value == item { Label(name,systemImage:"checkmark") }
                    else if required > level { Label(name,systemImage:"lock.fill") }
                    else { Text(name) }
                }
            }
        } label: {
            HStack {
                if field.read != nil, let color = RiderKit.Finish(rawValue:value) {
                    Circle().fill(RiderKit.color(color.rgb)).frame(width:15,height:15)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(selectionTitle).font(.system(size:13,weight:.semibold))
                        .lineLimit(1).minimumScaleFactor(0.78).foregroundStyle(value.isEmpty ? Paint.dim : .white)
                    if !value.isEmpty, let build = kit.measuredBuild, field.key == "tyres" || field.key == "crankset" {
                        Text("Measured · \(field.key == "tyres" ? build.tyreMM : build.crankMM) mm")
                            .font(.system(size: 11)).foregroundStyle(Paint.mint)
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.up.chevron.down").font(.system(size:11,weight:.bold)).foregroundStyle(Paint.dim)
            }.padding(.horizontal,12).frame(height:37).tile().contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).accessibilityLabel(field.label)
            .help(hint).accessibilityHint(hint)
    }

    private var palette: [UInt32] {
        switch field.key {
        case "skinColor": return RiderKit.Skin.allCases.map(\.rgb)
        case "hairColor","beardColor": return [0x171421,0x3e231d,0x7d442c,0xbd6126,0xf8c969,0xb7b5bd]
        default: return [0x152039,0xfffcf1,0xff5b28,0xff3f84,0x9170ff,0x22e2c6]
        }
    }

    private var color: some View {
        HStack(spacing:6) {
            ForEach(palette,id:\.self) { sample in
                Button { apply(String(format:"#%06X",sample)) } label: {
                    Circle().fill(RiderKit.color(sample)).frame(width:18,height:18)
                        .overlay(Circle().strokeBorder(.white.opacity(0.23)))
                        .overlay(Circle().stroke(.white,lineWidth:1.6).padding(-2.5).opacity(value != "" && sample == rgb ? 1:0))
                }.buttonStyle(.plain).help(String(format:"#%06X",sample))
                    .accessibilityLabel(String(format:"%@ #%06X",field.label,sample))
            }
            Spacer(minLength:0)
            ColorPicker(field.label,selection:Binding(get:{ RiderKit.color(rgb) },set:{ next in
                #if os(macOS)
                guard let c = NSColor(next).usingColorSpace(.sRGB) else { return }
                let bytes = [c.redComponent,c.greenComponent,c.blueComponent].map { min(255,max(0,Int(($0*255).rounded()))) }
                #else
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
                guard UIColor(next).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return }
                let bytes = [red, green, blue].map { min(255, max(0, Int(($0 * 255).rounded()))) }
                #endif
                apply(String(format:"#%02X%02X%02X",bytes[0],bytes[1],bytes[2]))
            }), supportsOpacity:false).labelsHidden().frame(width:31)
            Button {
                hex = String(format:"#%06X",rgb)
                editHex = true
            } label: {
                Text(value.isEmpty ? "Auto" : value).font(.system(size:11,weight:.semibold,design:.monospaced))
                    .foregroundStyle(value.isEmpty ? Paint.dim : .white).frame(width:63,height:29).tile()
            }.buttonStyle(.plain).help("Enter a hex color").popover(isPresented:$editHex) {
                HStack {
                    TextField("#RRGGBB",text:$hex).fieldStyle().frame(width:96)
                    let code = (hex.hasPrefix("#") ? "" : "#") + hex
                    Button("Apply") { apply(code); editHex = false }.buttonStyle(Press(accent:true,small:true))
                        .keyboardShortcut(.defaultAction).disabled((try? field.validated(code)) == nil)
                }.padding(14)
            }
        }
    }
}

struct StyleStrip: View {
    @Binding var draft: RiderKit
    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            Text("JERSEY STYLES").captionStyle()
            HStack(spacing:7) {
                ForEach(DesignCatalog.presets.keys.sorted(),id:\.self) { name in
                    let preset = DesignCatalog.presets[name] ?? [:]
                    Button {
                        let keys = Set(DesignCatalog.jerseyFields.map(\.key))
                        if let kit = try? DesignCatalog.applying(preset.filter { keys.contains($0.key) },to:draft) { draft = kit }
                    } label: {
                        HStack(spacing:6) {
                            PaletteChip(preset:preset)
                            Text(name).font(.system(size:12,weight:.semibold))
                        }.frame(maxWidth:.infinity).frame(height:41).tile()
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.vertical,14)
    }
}

private struct PaletteChip: View {
    let preset: [String:String]
    var body: some View {
        HStack(spacing:0) {
            ForEach(["jerseyColor","graphicColor","accentColor"],id:\.self) { key in
                RiderKit.color(UInt32((preset[key] ?? "").dropFirst(),radix:16) ?? 0)
                    .frame(width:10,height:32)
            }
        }.rotationEffect(.degrees(25)).frame(width:27,height:21)
            .clipShape(RoundedRectangle(cornerRadius:5))
            .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(Paint.line))
    }
}

struct LookShelf: View {
    @ObservedObject var game: Game
    @Binding var draft: RiderKit
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss
    private var key: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var looks: [String:RiderKit] { game.library.rider.looks ?? [:] }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Complete looks").font(.title2.bold())
            let edition = CatalogueBike.cycling1991
            Button {
                if let next = try? DesignCatalog.applying(RiderKit.cycling1991Look, to: draft) {
                    draft = next
                    dismiss()
                }
            } label: {
                HStack {
                    PaletteChip(preset: RiderKit.cycling1991Jersey)
                    Text(edition.name).bold()
                    Spacer()
                    if game.progress.level < edition.level { Image(systemName: "lock") }
                    Text("Level \(edition.level)").foregroundStyle(Paint.dim)
                }.contentShape(Rectangle()).frame(height:26)
            }.buttonStyle(.plain)
            ForEach(DesignCatalog.presets.keys.sorted(),id:\.self) { title in
                let preset = DesignCatalog.presets[title] ?? [:]
                Button {
                    if let next = try? DesignCatalog.applying(preset,to:draft) { draft = next; dismiss() }
                } label: {
                    HStack {
                        PaletteChip(preset:preset)
                        Text(title).bold()
                        Spacer()
                        Text(preset["frontWheel"] ?? "").foregroundStyle(Paint.dim)
                    }.contentShape(Rectangle()).frame(height:26)
                }.buttonStyle(.plain)
            }
            Divider()
            Text("SAVED ON THIS PROFILE").captionStyle()
            if !looks.isEmpty {
                ScrollView {
                    VStack(spacing:6) {
                        ForEach(looks.keys.sorted(),id:\.self) { title in
                            if let look = looks[title] {
                                HStack {
                                    Button {
                                        draft = look
                                        dismiss()
                                    } label: {
                                        HStack {
                                            Image(systemName:"tshirt.fill").foregroundStyle(look.jerseyColor)
                                            Text(title).lineLimit(1)
                                            Spacer()
                                            Text(look.bikeName).font(.caption).foregroundStyle(Paint.dim)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    IconButton(icon:"trash",label:"Delete "+title,size:28) {
                                        game.updateGarage { $0.looks?[title] = nil }
                                    }
                                }
                            }
                        }
                    }
                }.frame(height:min(146,CGFloat(looks.count)*35))
            }
            HStack {
                TextField("New look name",text:$name).fieldStyle()
                Button(looks[key] == nil ? "Keep draft" : "Replace") {
                    if game.updateGarage({ rider in
                        var list = rider.looks ?? [:]
                        list[key] = draft
                        rider.looks = list
                    }) { name = "" }
                }.buttonStyle(Press(accent:true,small:true)).disabled(key.isEmpty || key.count > 30)
            }
            Text("Saved looks include the rider, jersey and bike. Load one to preview it, then use Save kit to equip it.")
                .font(.caption).foregroundStyle(Paint.dim).fixedSize(horizontal:false,vertical:true)
        }.padding(20).frame(width:355)
    }
}
