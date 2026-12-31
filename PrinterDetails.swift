import SwiftUI

struct Supply:Identifiable {
    let id:Int
    let label:String
    let value:Int?
    let color:Color
}

extension Printer {
    var offline:Bool { status == "Offline" }
    var levels:[Supply] {
        let names = options["marker-names"]?.components(separatedBy:",").map { $0.trimmingCharacters(in:.whitespacesAndNewlines) } ?? []
        let amounts = options["marker-levels"]?.components(separatedBy:",") ?? []
        let colors = options["marker-colors"]?.components(separatedBy:",") ?? []
        return (0..<max(names.count,amounts.count)).map { n in
            let label = n < names.count && !names[n].isEmpty ? names[n] : "Supply \(n+1)"
            let level = n < amounts.count ? Int(amounts[n].trimmingCharacters(in:.whitespaces)) : nil
            var color:Color = .secondary
            if n < colors.count, colors[n].count == 7, let hex = Int(colors[n].dropFirst(),radix:16) {
                color = Color(red:Double(hex>>16)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255)
            } else {
                for (word,tint) in [("black",Color.black),("cyan",.cyan),("yellow",.yellow),("magenta",Color(red:0.89,green:0.08,blue:0.49))] where label.lowercased().contains(word) { color = tint }
            }
            return Supply(id:n,label:label,value:level.flatMap { (0...100).contains($0) ? $0 : nil },color:color)
        }
    }
    var low:Bool { levels.contains { ($0.value ?? 100) <= 15 } || status == "Low ink or toner" }
    func availableRoute(_ list:[Printer], selected:String) -> Printer {
        let group = routes(list)
        let choice = preferredRoute(list)
        if let current = group.first(where:{$0.id == selected && $0.available}) { return current }
        return choice.available ? choice : group.first(where:{$0.available}) ?? choice
    }
    var indicator:Color {
        if offline { return .red }
        if stateLabel == "Unknown" { return .gray }
        if stateLabel == "Printing" { return .accentColor }
        return stateLabel == "Ready" ? .green : .orange
    }
    var stateLabel:String {
        if offline { return "Offline" }
        if status.isEmpty { return "Unknown" }
        if status == "Idle" { return low ? "Low supply" : "Ready" }
        return status
    }
    var physicalKey:String? {
        let uri = URLComponents(string:options["device-uri"] ?? "")
        let id = options["printer-device-id"]?.components(separatedBy:";").first { $0.uppercased().hasPrefix("SN:") || $0.uppercased().hasPrefix("SERN:") }?.split(separator:":").last.map(String.init)
        guard let serial = options["printer-serial-number"] ?? id ?? uri?.queryItems?.first(where:{$0.name.lowercased()=="serial"})?.value,
              serial.count >= 5, Set(serial).count > 1, !["unknown","none","123456","12345678"].contains(serial.lowercased()),
              let model = options["printer-make-and-model"]?.components(separatedBy:",").first, !model.isEmpty else { return nil }
        return (model+"-"+serial).lowercased()
    }
    var route:String { connection == "Network" ? "Network" : connection.isEmpty ? id : connection }
    func candidate(_ list:[Printer]) -> Printer? {
        guard !modelKey.isEmpty, ["Network","USB"].contains(connection) else { return nil }
        let group = list.filter { $0.modelKey == modelKey && ["Network","USB"].contains($0.connection) }
        guard group.count == 2, let other = group.first(where:{$0.connection != connection}) else { return nil }
        if let a = physicalKey, let b = other.physicalKey, a != b { return nil }
        return other
    }
    func pairKey(_ other:Printer) -> String {
        "pair."+modelKey+"."+[id,other.id].sorted().joined(separator:"/")
    }
    func routeKey(_ list:[Printer]) -> String? {
        if let other = candidate(list), UserDefaults.standard.bool(forKey:pairKey(other)) { return pairKey(other) }
        return physicalKey
    }
    func routes(_ list:[Printer]) -> [Printer] {
        if let other = candidate(list), let flag = UserDefaults.standard.object(forKey:pairKey(other)) as? Bool {
            return flag ? [self,other].sorted{$0.connection < $1.connection} : [self]
        }
        guard let key = physicalKey else { return [self] }
        let group = list.filter { $0.physicalKey == key }
        return group.count == 2 && Set(group.map(\.connection)) == ["Network","USB"] ? group : [self]
    }
    var monoOnly:Bool {
        if let flag = options["color-supported"] { return ["false","0","no"].contains(flag.lowercased()) }
        if let modes = options["print-color-mode-supported"] { return modes.lowercased() == "monochrome" }
        if let kind = options["printer-type"].flatMap(UInt32.init), kind & 4 != 0 { return kind & 8 == 0 }
        return false
    }
    var simplexOnly:Bool { options["sides-supported"] == "one-sided" }
    func supported(_ style:PrintStyle) -> PrintStyle {
        var copy = style
        if monoOnly { copy.mono = true }
        if simplexOnly { copy.duplex = false }
        return copy
    }
}

struct PrinterHeading:View {
    let p:Printer
    var merged = false
    var body:some View {
        HStack(spacing:12) {
            Group {
                if let icon = p.icon { Image(nsImage:icon).resizable().scaledToFit() }
                else { Image(systemName:"printer.fill").font(.title2).foregroundStyle(.secondary) }
            }.frame(width:38,height:38).overlay(alignment:.bottomTrailing) {
                Circle().fill(p.indicator)
                    .frame(width:11,height:11).overlay(Circle().stroke(Color(nsColor:.controlBackgroundColor),lineWidth:2))
            }
            VStack(alignment:.leading,spacing:3) {
                Text(p.name).fontWeight(.medium).lineLimit(2).help(p.name)
                Text((merged ? "USB + Network" : p.route)+" · "+p.stateLabel).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.vertical,3).contentShape(Rectangle())
    }
}

struct SupplyView:View {
    let p:Printer
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(p.offline ? "Last known levels · Offline" : "Reported ink and toner").fontWeight(.medium)
            if p.levels.isEmpty { Text("Levels unavailable").foregroundStyle(.secondary) }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:58),spacing:6)],spacing:12) {
                ForEach(p.levels) { item in
                    VStack(spacing:4) {
                        ZStack(alignment:.bottom) {
                            RoundedRectangle(cornerRadius:7).fill(.quaternary)
                            if let level = item.value {
                                Rectangle().fill(item.color).frame(height:54*CGFloat(level)/100)
                            } else {
                                Image(systemName:"questionmark").foregroundStyle(.secondary).frame(height:54)
                            }
                        }.frame(width:30,height:54).clipShape(RoundedRectangle(cornerRadius:7))
                            .overlay(RoundedRectangle(cornerRadius:7).stroke(.secondary.opacity(0.35)))
                        Text(item.value.map { "\($0)%" } ?? "—").monospacedDigit().fontWeight(.medium)
                        Text(item.label).font(.caption).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).help(item.label)
                    }.accessibilityElement(children:.ignore)
                        .accessibilityLabel(Text(item.label))
                        .accessibilityValue(Text(item.value.map { "\($0)%" } ?? "Level unavailable"))
                }
            }.opacity(p.offline ? 0.5 : 1)
            if !p.offline && p.low { Label("Low ink or toner",systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
        }.padding(.vertical,4)
    }
}

extension Printer {
    var pairStorage:String { "mergedRoute."+id }
    func rememberPair(_ other:Printer) {
        UserDefaults.standard.set(["id":other.id,"model":modelKey,"route":other.connection,"selfRoute":connection],forKey:pairStorage)
    }
    func rememberedPeer(_ list:[Printer]) -> String? {
        guard let entry = UserDefaults.standard.dictionary(forKey:pairStorage) as? [String:String],
              entry["model"] == modelKey, entry["selfRoute"] == connection,
              let key = entry["id"], !list.contains(where:{$0.id == key}) else { return nil }
        return entry["route"]
    }
    func preferredRoute(_ list:[Printer]) -> Printer {
        let group = routes(list)
        let key = routeKey(list) ?? ""
        let saved = UserDefaults.standard.string(forKey:"defaultRoute."+key) ?? UserDefaults.standard.string(forKey:"route."+key)
        return group.first(where:{$0.id == saved}) ?? self
    }
}
