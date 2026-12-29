import SwiftUI

struct DeviceOption:Identifiable {
    let id:String
    let title:String
    let values:[String]
    let standard:String?
    static let labels = [
        "mediatype":"Paper type","media-type":"Paper type","brmediatype":"Paper type","cnmediatype":"Paper type","efmediatype":"Paper type",
        "inputslot":"Paper source","media-source":"Paper source","brpapersource":"Paper source","cnfeed":"Paper source","papersource":"Paper source",
        "resolution":"Resolution","printer-resolution":"Resolution","brresolution":"Resolution",
        "outputbin":"Output tray","output-bin":"Output tray","tonersave":"Save toner","brtonersave":"Save toner","cnuseeconomy":"Economy mode",
        "hpeconomode":"Economy mode","economode":"Economy mode",
        "printquality":"Driver quality","cupsprintquality":"Driver quality","brquality":"Driver quality","cnquality":"Driver quality","hpprintquality":"Driver quality","efquality":"Driver quality"
    ]
    static func parse(_ text:String) -> [DeviceOption] {
        var found = [DeviceOption]()
        for line in text.split(separator:"\n") {
            guard let colon = line.lastIndex(of:":"),
                  let raw = line[..<colon].split(separator:"/").first else { continue }
            let key = raw.trimmingCharacters(in:.whitespaces)
            guard let label = labels[key.lowercased()], !found.contains(where:{$0.title == label}) else { continue }
            var values = [String]()
            var standard:String?
            for word in line[line.index(after:colon)...].split(whereSeparator:{$0.isWhitespace}) {
                let value = String(word.dropFirst(word.first == "*" ? 1 : 0))
                guard value.range(of:"^[A-Za-z0-9_+.-]{1,100}$",options:.regularExpression) != nil,
                      !value.hasPrefix("Custom."), !values.contains(value) else { continue }
                if word.first == "*" { standard = value }
                values.append(value)
            }
            if values.count > 1 { found.append(DeviceOption(id:key,title:label,values:values,standard:standard)) }
        }
        return found.sorted{$0.title < $1.title}
    }
    static func read(_ name:String) throws -> [DeviceOption] {
        parse(try run("/usr/bin/lpoptions",["-p",name,"-l"]))
    }
    static func arguments(_ selection:[String:String], from options:[DeviceOption]) throws -> [String] {
        var args = [String]()
        for key in selection.keys.sorted() {
            guard let value = selection[key], !value.isEmpty else { continue }
            guard options.contains(where:{$0.id == key && $0.values.contains(value)}) else {
                throw Failure("Printer options changed. Refresh the driver options and try again.")
            }
            args += ["-o",key+"="+value]
        }
        return args
    }
    static func display(_ raw:String) -> String {
        raw.replacingOccurrences(of:"_",with:" ").replacingOccurrences(of:"([a-z])([A-Z])",with:"$1 $2",options:.regularExpression)
    }
}

struct DeviceControls:View {
    let queue:String
    @Binding var selections:[String:String]
    @Binding var quality:Int
    @State private var options = [DeviceOption]()
    @State private var pending = true
    @State private var refresh = UUID()
    @State private var problem = ""
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Printer options").font(.headline)
                Spacer()
                if pending { ProgressView().controlSize(.small) }
                Button { selections = [:]; refresh = UUID() } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.borderless).help("Reset and refresh printer options").disabled(pending)
            }
            if !pending && options.isEmpty {
                Text(problem.isEmpty ? "This queue reports no additional options." : problem).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(options) { item in
                Picker(item.title,selection:Binding(get:{selections[item.id] ?? ""},set:{ value in
                    if value.isEmpty { selections.removeValue(forKey:item.id) }
                    else {
                        selections[item.id] = value
                        if item.title == "Driver quality" || item.title == "Resolution" { quality = 0 }
                    }
                })) {
                    Text(item.standard.map { "Default · "+DeviceOption.display($0) } ?? "Printer default").tag("")
                    ForEach(item.values,id:\.self) { value in Text(DeviceOption.display(value)).tag(value) }
                }
            }
        }.task(id:refresh) {
            pending = true
            let result = await Task.detached(priority:.utility) { try? DeviceOption.read(queue) }.value
            guard !Task.isCancelled else { return }
            problem = result == nil ? "Couldn’t read the driver. Try refreshing." : ""
            options = result ?? []
            pending = false
        }
    }
}
