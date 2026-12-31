import Foundation
import Network
import ImageIO

struct ScanIssue:LocalizedError {
    let reason:String
    init(_ reason:String) { self.reason = reason }
    var errorDescription:String? { reason }
}

final class ScanXML:NSObject,XMLParserDelegate {
    var fields:[String:[String]] = [:]
    var path = [String]()
    var content = ""
    init(_ data:Data) throws {
        super.init()
        guard data.count < 4_000_000, data.range(of:Data("<!DOCTYPE".utf8)) == nil else { throw ScanIssue("Unexpected scanner description.") }
        let reader = XMLParser(data:data)
        reader.shouldProcessNamespaces = true
        reader.shouldResolveExternalEntities = false
        reader.delegate = self
        guard reader.parse() else { throw ScanIssue("The address didn’t return a scanner description.") }
    }
    func parser(_ p:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
        path.append(name)
        if path.count > 64 { p.abortParsing() }
        content = ""
    }
    func parser(_ p:XMLParser,foundCharacters text:String) { content += text }
    func parser(_ p:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        fields[path.joined(separator:"/"),default:[]].append(content.trimmingCharacters(in:.whitespacesAndNewlines))
        content = ""
        path.removeLast()
    }
    func values(_ key:String) -> [String] {
        fields.filter { $0.key == key || $0.key.hasSuffix("/"+key) }.flatMap { $0.value }
    }
}
final class LocalSession:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void) { completionHandler(nil) }
}
struct ScanLink:Identifiable,Equatable {
    let url:URL
    let wsd:Bool
    var id:String { url.absoluteString }
    var kind:String { wsd ? "WSD" : "AirScan" }
    static func local(_ host:String) -> Bool {
        if host.lowercased().hasSuffix(".local") && host.count > 6 { return true }
        let parts = host.components(separatedBy:".")
        let n = parts.compactMap { UInt8($0) }
        guard n.count == 4, n.map({String($0)}) == parts else { return false }
        return n[0] == 10 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254)
    }
    static func address(_ raw:String,wsd:Bool) throws -> ScanLink {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard var c = URLComponents(string:text.contains("://") ? text : "http://"+text),
              let h = c.host, local(h), ["http","https"].contains(c.scheme), c.user == nil, c.password == nil, c.fragment == nil, c.query == nil else {
            throw ScanIssue("Enter a local IPv4 address or a .local scanner name.")
        }
        if c.path.isEmpty || c.path == "/" {
            if wsd { c.port = c.port ?? 5357; c.path = "/" }
            else { c.path = "/eSCL" }
        }
        guard let url = c.url else { throw ScanIssue("Check the scanner address.") }
        return ScanLink(url:url,wsd:wsd)
    }
    static let session:URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 150
        return URLSession(configuration:configuration,delegate:LocalSession(),delegateQueue:nil)
    }()
    static let ns = "http://schemas.microsoft.com/windows/2006/08/wdp/scan"
    static let addr = "http://schemas.xmlsoap.org/ws/2004/08/addressing"
    static func escape(_ s:String) -> String {
        s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
    }
    func envelope(_ action:String,_ body:String) -> String {
        let a = Self.addr
        return """
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:a="\(a)" xmlns:w="\(Self.ns)"><s:Header>
        <a:MessageID>urn:uuid:\(UUID().uuidString)</a:MessageID><a:To>\(Self.escape(id))</a:To>
        <a:ReplyTo><a:Address>\(a)/role/anonymous</a:Address></a:ReplyTo><a:Action>\(action)</a:Action>
        </s:Header><s:Body>\(body)</s:Body></s:Envelope>
        """
    }
    typealias Exchange = (URLRequest) async throws -> (Data,HTTPURLResponse)
    static func send(_ request:URLRequest) async throws -> (Data,HTTPURLResponse) {
        let (bytes,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse else { throw ScanIssue("No response from the scanner.") }
        return (bytes,http)
    }
    func request(_ endpoint:URL,body:String? = nil,timeout:Double = 6) -> URLRequest {
        var r = URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        if let body {
            r.httpMethod = "POST"
            r.httpBody = Data(body.utf8)
            r.setValue(wsd ? "application/soap+xml; charset=utf-8" : "text/xml; charset=utf-8",forHTTPHeaderField:"Content-Type")
        }
        return r
    }
    func soap(_ op:String,_ args:String,timeout:Double = 6) -> URLRequest {
        request(url,body:envelope(Self.ns+"/"+op,"<w:\(op)Request>\(args)</w:\(op)Request>"),timeout:timeout)
    }
    func inspect(_ exchange:Exchange = send) async throws -> ScanProfile {
        let r = wsd ? soap("GetScannerElements","<w:RequestedElements><w:Name>w:ScannerConfiguration</w:Name><w:Name>w:ScannerDescription</w:Name></w:RequestedElements>") : request(url.appendingPathComponent("ScannerCapabilities"))
        let (data,response) = try await exchange(r)
        guard response.statusCode == 200 else { throw ScanIssue("Scanner service returned HTTP \(response.statusCode).") }
        return try ScanProfile(self,ScanXML(data))
    }
    static func localEndpoints(_ values:[String],host:String) -> [ScanLink] {
        var seen = Set<String>()
        return values.flatMap { $0.split(whereSeparator:{ $0.isWhitespace }) }.compactMap {
            guard let link = try? Self.address(String($0),wsd:true),
                  link.url.host?.lowercased() == host.lowercased(), seen.insert(link.id).inserted else { return nil }
            return link
        }
    }
    func resolveWSD() async throws -> ScanProfile {
        // Ask this printer only for its WS-Discovery metadata address.
        let host = url.host!
        let discovery = "http://schemas.xmlsoap.org/ws/2005/04/discovery"
        let probe = envelope(discovery+"/Probe","<d:Probe xmlns:d=\"\(discovery)\"/>").replacingOccurrences(of:Self.escape(id),with:"urn:schemas-xmlsoap-org:ws:2005:04:discovery")
        let packet:Data? = await withCheckedContinuation { continuation in
            let pipe = NWConnection(host:NWEndpoint.Host(host),port:3702,using:.udp)
            let queue = DispatchQueue(label:"SimpleScan.discovery")
            final class Once:@unchecked Sendable { var done = false }
            let gate = Once()
            @Sendable func finish(_ data:Data?) {
                if gate.done { return }
                gate.done = true
                pipe.cancel()
                continuation.resume(returning:data)
            }
            pipe.start(queue:queue)
            pipe.send(content:Data(probe.utf8),completion:.contentProcessed { error in if error != nil { finish(nil) } })
            pipe.receiveMessage { bytes,_,_,_ in finish(bytes) }
            queue.asyncAfter(deadline:.now()+2) { finish(nil) }
        }
        try Task.checkCancellation()
        var endpoint = self
        if let packet, let desc = try? ScanXML(packet),
           let candidate = Self.localEndpoints(desc.values("XAddrs"),host:host).first { endpoint = candidate }
        let body = endpoint.envelope("http://schemas.xmlsoap.org/ws/2004/09/transfer/Get","")
        let (data,_) = try await Self.send(endpoint.request(endpoint.url,body:body))
        let xml = try ScanXML(data)
        let links = Self.localEndpoints(xml.values("Hosted/EndpointReference/Address"),host:host)
        let ordered = links.filter { $0.id.lowercased().contains("scan") } + links.filter { !$0.id.lowercased().contains("scan") }
        for link in ordered.prefix(6) where link != endpoint {
            try Task.checkCancellation()
            if let profile = try? await link.inspect() { return profile }
        }
        try Task.checkCancellation()
        return try await endpoint.inspect()
    }
}

struct ScanProfile {
    let link:ScanLink
    let resolutions:[Int]
    let colors:[String]
    let width:Int
    let height:Int
    let format:String
    let feeder:Bool
    init(_ link:ScanLink,_ xml:ScanXML) throws {
        self.link = link
        let w = link.wsd
        guard !xml.values(w ? "ScannerConfiguration" : "ScannerCapabilities").isEmpty else { throw ScanIssue("No compatible scanner at this address.") }
        let platen = w ? "Platen" : "PlatenInputCaps"
        feeder = xml.values(platen).isEmpty && !xml.values(w ? "ADF" : "AdfSimplexInputCaps").isEmpty
        let useFeeder = feeder
        let source = useFeeder ? (w ? "ADFFront" : "AdfSimplexInputCaps") : platen
        func read(_ key:String) -> [String] {
            let values = xml.fields.filter { $0.key.contains("/"+source+"/") && $0.key.hasSuffix("/"+key) }.flatMap { $0.value }
            return values.isEmpty ? xml.values(key) : values
        }
        let dpi = read(w ? "Widths/Width" : "XResolution").compactMap(Int.init).filter { (50...600).contains($0) }
        resolutions = dpi.isEmpty ? [300] : Array(Set(dpi)).sorted()
        let modes = read(w ? "ColorEntry" : "ColorMode")
        colors = modes.isEmpty ? ["RGB24","Grayscale8"] : ["RGB24","Grayscale8","BlackAndWhite1"].filter(modes.contains)
        let formats = w ? read("FormatValue") : read("DocumentFormat")+read("DocumentFormatExt")
        let allowed = w ? ["jfif","exif","png","tiff-single-uncompressed"] : ["image/jpeg","image/png","application/pdf"]
        guard !colors.isEmpty, let match = allowed.first(where:{formats.isEmpty || formats.contains($0)}) else { throw ScanIssue("This scanner needs a different color or image format. Try the macOS scanner.") }
        format = match
        width = read(w ? (useFeeder ? "ADFMaximumSize/Width" : "PlatenMaximumSize/Width") : "MaxWidth").compactMap(Int.init).first ?? (w ? 8500 : 2550)
        height = read(w ? (useFeeder ? "ADFMaximumSize/Height" : "PlatenMaximumSize/Height") : "MaxHeight").compactMap(Int.init).first ?? (w ? 11000 : 3300)
    }
    func ticket(_ dpi:Int,_ color:String) -> URLRequest {
        let source = feeder ? (link.wsd ? "ADF" : "Feeder") : "Platen"
        if link.wsd {
            return link.soap("CreateScanJob","""
            <w:ScanTicket><w:JobDescription><w:JobName>SimpleScan</w:JobName><w:JobOriginatingUserName>SimpleScan</w:JobOriginatingUserName></w:JobDescription>
            <w:DocumentParameters><w:Format>\(format)</w:Format><w:ImagesToTransfer>1</w:ImagesToTransfer>
            <w:InputSize><w:InputMediaSize><w:Width>\(width)</w:Width><w:Height>\(height)</w:Height></w:InputMediaSize></w:InputSize>
            <w:InputSource>\(source)</w:InputSource><w:MediaSides><w:MediaFront><w:ColorProcessing>\(color)</w:ColorProcessing>
            <w:Resolution><w:Width>\(dpi)</w:Width><w:Height>\(dpi)</w:Height></w:Resolution>
            <w:ScanRegion><w:ScanRegionXOffset>0</w:ScanRegionXOffset><w:ScanRegionYOffset>0</w:ScanRegionYOffset><w:ScanRegionWidth>\(width)</w:ScanRegionWidth><w:ScanRegionHeight>\(height)</w:ScanRegionHeight></w:ScanRegion>
            </w:MediaFront></w:MediaSides></w:DocumentParameters></w:ScanTicket>
            """,timeout:30)
        }
        return link.request(link.url.appendingPathComponent("ScanJobs"),body:"""
        <scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
        <pwg:Version>2.0</pwg:Version><pwg:ScanRegions><pwg:ScanRegion><pwg:XOffset>0</pwg:XOffset><pwg:YOffset>0</pwg:YOffset><pwg:Width>\(width)</pwg:Width><pwg:Height>\(height)</pwg:Height></pwg:ScanRegion></pwg:ScanRegions>
        <pwg:InputSource>\(source)</pwg:InputSource><scan:ColorMode>\(color)</scan:ColorMode><pwg:DocumentFormat>\(format)</pwg:DocumentFormat>
        <scan:XResolution>\(dpi)</scan:XResolution><scan:YResolution>\(dpi)</scan:YResolution></scan:ScanSettings>
        """,timeout:30)
    }
    func scan(_ dpi:Int,_ color:String,exchange:ScanLink.Exchange = ScanLink.send) async throws -> Data {
        let (job,response) = try await exchange(ticket(dpi,color))
        guard (200..<300).contains(response.statusCode) else { throw ScanIssue("Scanner rejected the job. Check the source and resolution.") }
        let fetch:URLRequest
        var cancel:URLRequest
        if link.wsd {
            let xml = try ScanXML(job)
            guard let id = xml.values("JobId").first.flatMap(Int.init),let token = xml.values("JobToken").first else { throw ScanIssue("WSD didn’t return a scan job.") }
            fetch = link.soap("RetrieveImage","<w:DocumentDescription><w:DocumentName>Scan.jpg</w:DocumentName></w:DocumentDescription><w:JobId>\(id)</w:JobId><w:JobToken>\(ScanLink.escape(token))</w:JobToken>",timeout:120)
            cancel = link.soap("CancelJob","<w:JobId>\(id)</w:JobId>")
        } else {
            guard let location = response.value(forHTTPHeaderField:"Location"),let jobURL = URL(string:location,relativeTo:response.url)?.absoluteURL,jobURL.path.contains("/ScanJobs/") else { throw ScanIssue("Missing scan job address.") }
            let localJob = link.url.appendingPathComponent("ScanJobs").appendingPathComponent(jobURL.lastPathComponent)
            fetch = link.request(localJob.appendingPathComponent("NextDocument"),timeout:120)
            cancel = link.request(localJob)
            cancel.httpMethod = "DELETE"
        }
        do {
            for _ in 0..<12 {
                try Task.checkCancellation()
                let (data,http) = try await exchange(fetch)
                if http.statusCode == 503 { try await Task.sleep(nanoseconds:700_000_000); continue }
                guard http.statusCode == 200 else { throw ScanIssue("Couldn’t retrieve the scan.") }
                if link.wsd, let header = http.value(forHTTPHeaderField:"Content-Type"),header.lowercased().contains("multipart"),
                   let token = header.components(separatedBy:";").first(where:{$0.lowercased().contains("boundary=")})?.split(separator:"=",maxSplits:1).last {
                    let boundary = Data(("--"+String(token).trimmingCharacters(in:CharacterSet(charactersIn:"\" "))).utf8)
                    if let first = data.range(of:boundary),let second = data.range(of:boundary,in:first.upperBound..<data.endIndex),
                       let start = data.range(of:Data("\r\n\r\n".utf8),in:second.upperBound..<data.endIndex),
                       let end = data.range(of:boundary,in:start.upperBound..<data.endIndex), end.lowerBound >= start.upperBound+2 {
                        return data.subdata(in:start.upperBound..<(end.lowerBound-2))
                    }
                }
                return data
            }
            throw ScanIssue("Scanner is busy. Try again.")
        } catch {
            let cleanup = cancel
            _ = try? await Task.detached { try await ScanLink.send(cleanup) }.value
            throw error
        }
    }
}

func runNetworkTests() {
    let done = DispatchSemaphore(value:0)
    Task.detached {
        do {
            precondition(!ScanLink.local("8.8.8.8") && ScanLink.local("192.168.1.55"))
            precondition((try? ScanLink.address("  ",wsd:false)) == nil)
            precondition((try? ScanLink.address("8.8.8.8",wsd:false)) == nil)
            precondition((try? ScanLink.address(" scanner.local ",wsd:true)) != nil)
            for wsd in [true,false] {
                let link = try ScanLink.address("192.168.1.55",wsd:wsd)
                let fixture:ScanLink.Exchange = { request in
                    let body = String(decoding:request.httpBody ?? Data(),as:UTF8.self)
                    var headers = [String:String]()
                    var code = 200
                    let answer:String
                    if wsd {
                        precondition(!request.url!.path.contains("eSCL"))
                        if body.contains("GetScannerElements") {
                            answer = "<ScannerConfiguration><Platen><Widths><Width>300</Width></Widths><ColorEntry>RGB24</ColorEntry></Platen><FormatValue>jfif</FormatValue></ScannerConfiguration>"
                        } else if body.contains("CreateScanJob") {
                            answer = "<Job><JobId>9</JobId><JobToken>token</JobToken></Job>"
                        } else {
                            precondition(body.contains("RetrieveImage") && body.contains("token"))
                            headers["Content-Type"] = "multipart/related; boundary=xyz"
                            answer = "--xyz\r\nxml\r\n--xyz\r\nContent-Type: image/jpeg\r\n\r\nimage\r\n--xyz--"
                        }
                    } else if request.url!.lastPathComponent == "ScannerCapabilities" {
                        answer = "<ScannerCapabilities><PlatenInputCaps><XResolution>300</XResolution><ColorMode>RGB24</ColorMode></PlatenInputCaps></ScannerCapabilities>"
                    } else if request.httpMethod == "POST" {
                        code = 201
                        headers["Location"] = "/eSCL/ScanJobs/7"
                        answer = ""
                    } else {
                        precondition(request.url!.path == "/eSCL/ScanJobs/7/NextDocument")
                        answer = "image"
                    }
                    return (Data(answer.utf8),HTTPURLResponse(url:request.url!,statusCode:code,httpVersion:nil,headerFields:headers)!)
                }
                let profile = try await link.inspect(fixture)
                let bytes = try await profile.scan(300,"RGB24",exchange:fixture)
                precondition(bytes == Data("image".utf8))
            }
            print("Simulated WSD-only and eSCL jobs passed")
            try await VendorScan.test()
            done.signal()
        } catch { fatalError(error.localizedDescription) }
    }
    precondition(done.wait(timeout:.now()+32) == .success)
}
