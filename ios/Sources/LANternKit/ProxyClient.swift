import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ModelSummary: Codable, Identifiable, Hashable, Sendable {
    public let provider: String
    public let id: String
    public let title: String
    public let author: String?
    public let thumbnail: String?
    public let url: String?
    public let likes: Int
    public let nsfw: Bool
    public var marketplaceIdentity: String { "\(provider):\(id)" }
}

public struct ModelFile: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let size: Int?
    public let kind: String
}

public struct FilamentUse: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let type: String
    public let color: String
    public let usedG: Double
    enum CodingKeys: String, CodingKey { case id, type, color, usedG = "used_g" }
    public init(id: Int, type: String, color: String, usedG: Double) {
        self.id = id; self.type = type; self.color = color; self.usedG = usedG
    }
}

public struct SliceJob: Codable, Sendable {
    public let id: String
    public let state: String
    public let error: String?
    public let title: String
    public let filaments: [String]
    public let filamentInfo: [FilamentUse]
    public let cached: Bool?
    public let plate: Int?
    public let prediction: Int?        // estimated print time in seconds
    public let weight: Double?         // grams
    public let warnings: [String]?
    public let outside: Bool?
    public let nozzleDiameter: String?
    public let bedType: String?
    enum CodingKeys: String, CodingKey {
        case id, state, error, title, filaments, filamentInfo = "filament_info", cached, plate, prediction, weight, warnings, outside, nozzleDiameter = "nozzle_diameter", bedType = "bed_type"
    }
}

/// Plates of a model, read before slicing it.
public struct ModelInspection: Codable, Sendable {
    public struct Plate: Codable, Identifiable, Hashable, Sendable {
        public var id: Int { index }
        public let index: Int
        public let name: String
        public let objects: [String]
        public let thumbnail: Data?
    }
    public let plates: [Plate]
    public let printerModel: String
    enum CodingKeys: String, CodingKey { case plates, printerModel = "printer_model" }

    /// True when the project was laid out for a different printer bed, so auto-arrange is worth defaulting to.
    public var needsArrange: Bool { !printerModel.isEmpty && !printerModel.contains("X1") }
}

/// An object on the plate being printed. The footprint is in fractions of the bed, from the back left corner.
public struct PrintObject: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let x, y, w, h: Double?
}

public struct UploadResult: Codable, Sendable {
    public let remoteName: String
    public let md5: String
    public let subtaskName: String
    enum CodingKeys: String, CodingKey { case remoteName = "remote_name", md5, subtaskName = "subtask_name" }
}

public struct ProxyClient: Sendable {
    public var baseURL: URL
    public var token: String

    public init(baseURL: URL, token: String = "") {
        self.baseURL = baseURL
        self.token = token
    }

    public enum ProxyError: LocalizedError {
        case http(Int, String)
        case chooseFile([String])
        public var errorDescription: String? {
            if case .chooseFile = self { return "Choose a file from the ZIP." }
            if case let .http(code, msg) = self { return "Proxy error \(code): \(msg)" }
            return nil
        }
    }

    func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET", body: Encodable? = nil,
                 rawBody: Data? = nil, timeout: TimeInterval = 60) async throws -> Data {
        try await requestWithResponse(path, query: query, method: method, body: body, rawBody: rawBody, timeout: timeout).0
    }

    private func requestWithResponse(_ path: String, query: [URLQueryItem] = [], method: String = "GET",
                                     body: Encodable? = nil, rawBody: Data? = nil, timeout: TimeInterval = 60) async throws -> (Data, URLResponse) {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        if let rawBody {
            req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            req.httpBody = rawBody
            req.timeoutInterval = 300
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw ProxyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return (data, resp)
    }

    public enum Sort: String, CaseIterable, Sendable { case relevant, popular, newest }

    /// Empty `query` browses (popular/newest) instead of searching.
    public func search(_ q: String = "", page: Int = 1, sort: Sort = .relevant, nsfw: Bool = false) async throws -> [ModelSummary] {
        try await searchWithWarnings(q, page: page, sort: sort, nsfw: nsfw).models
    }

    public struct SearchResults: Sendable {
        public let models: [ModelSummary]
        public let failedProviders: [String]
    }

    public func searchWithWarnings(_ q: String = "", page: Int = 1, sort: Sort = .relevant,
                                   nsfw: Bool = false) async throws -> SearchResults {
        let items: [URLQueryItem] = [.init(name: "q", value: q), .init(name: "page", value: String(page)),
                                     .init(name: "sort", value: sort.rawValue), .init(name: "nsfw", value: nsfw ? "true" : "false")]
        let (data, response) = try await requestWithResponse("api/search", query: items)
        let failed = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-LANtern-Failed-Providers") ?? ""
        return SearchResults(models: try JSONDecoder().decode([ModelSummary].self, from: data),
                             failedProviders: failed.split(separator: ",").map(String.init))
    }

    /// MJPEG stream URL for the printer camera; the token rides in the query so `AsyncImage`-style loaders work.
    public func cameraURL(printerIP: String, accessCode: String) -> URL? {
        var c = URLComponents(url: baseURL.appendingPathComponent("api/camera/mjpeg"), resolvingAgainstBaseURL: false)
        c?.queryItems = [.init(name: "ip", value: printerIP), .init(name: "code", value: accessCode),
                         .init(name: "token", value: token)]
        return c?.url
    }

    public struct PrinterFile: Codable, Identifiable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        public let isDir: Bool
        public let size: Int
        public let modified: String
        enum CodingKeys: String, CodingKey { case name, isDir = "is_dir", size, modified }
    }

    struct PrinterBody: Encodable { let printer_ip, access_code: String }

    public struct FirmwareReleases: Decodable, Sendable {
        public let versions: [String]
        public let source: String
        public let error: String?
    }

    public func firmwareReleases() async throws -> FirmwareReleases {
        try JSONDecoder().decode(FirmwareReleases.self, from: try await request("api/firmware"))
    }

    public func stageFirmware(printerIP: String, accessCode: String, version: String) async throws -> String {
        struct Reply: Decodable { let filename: String }
        let d = try await request("api/firmware/stage", query: [.init(name: "version", value: version)], method: "POST",
                                  body: PrinterBody(printer_ip: printerIP, access_code: accessCode), timeout: 600)
        return try JSONDecoder().decode(Reply.self, from: d).filename
    }

    public func manage(printerIP: String, accessCode: String, action: String, path: String, name: String = "") async throws {
        struct Body: Encodable { let printer_ip, access_code, action, path, name: String }
        _ = try await request("api/printer/manage", method: "POST",
                              body: Body(printer_ip: printerIP, access_code: accessCode, action: action, path: path, name: name))
    }

    public func download(printerIP: String, accessCode: String, path: String) async throws -> Data {
        var c = URLComponents(url: baseURL.appendingPathComponent("api/printer/download"), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "ip", value: printerIP), .init(name: "code", value: accessCode),
                        .init(name: "path", value: path)]
        if !token.isEmpty { c.queryItems?.append(.init(name: "token", value: token)) }
        let (data, response) = try await URLSession.shared.data(from: c.url!)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 { throw ProxyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "") }
        return data
    }

    public func uploadFile(printerIP: String, accessCode: String, path: String, name: String, data: Data) async throws {
        _ = try await request("api/printer/upload", query: [.init(name: "ip", value: printerIP), .init(name: "code", value: accessCode),
                                                             .init(name: "path", value: path), .init(name: "filename", value: name)],
                              method: "POST", rawBody: data)
    }

    public func printerFiles(printerIP: String, accessCode: String, path: String = "/") async throws -> [PrinterFile] {
        let d = try await request("api/printer/files", query: [.init(name: "path", value: path)], method: "POST",
                                  body: PrinterBody(printer_ip: printerIP, access_code: accessCode))
        return try JSONDecoder().decode([PrinterFile].self, from: d)
    }

    public struct Diagnostics: Decodable, Sendable {
        public struct Push: Decodable, Sendable {
            public struct Kind: Decodable, Sendable {
                public let registered: Double?
                public let attempt: Double?
                public let success: Double?
                public let failure: Double?
                public let invalidated: Double?
                public let invalidatedCount: Int?
                public let detail: String?
                enum CodingKeys: String, CodingKey { case registered, attempt, success, failure, invalidated, invalidatedCount = "invalidated_count", detail }
            }
            public let enabled: Bool
            public let sandbox: Bool
            public let tokens: [String: Int]
            public let kinds: [String: Kind]
            public let guidance: String
        }
        public let apns, sandbox, monitor: Bool
        public let startTokens, updateTokens: Int
        public let monitorConnected: Bool?
        public let monitorError: String?
        public let push: Push?
        enum CodingKeys: String, CodingKey { case apns, sandbox, monitor, startTokens = "start_tokens", updateTokens = "update_tokens", monitorConnected = "monitor_connected", monitorError = "monitor_error", push }
    }

    public func health() async throws -> Bool {
        let (data, response) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("health"))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
        struct Reply: Decodable { let ok: Bool }
        return try JSONDecoder().decode(Reply.self, from: data).ok
    }

    public func diagnostics(serial: String) async throws -> Diagnostics {
        try JSONDecoder().decode(Diagnostics.self, from: try await request("api/diagnostics",
                                                                          query: [.init(name: "serial", value: serial)]))
    }

    public func cameraCheck(printerIP: String, accessCode: String) async throws -> Bool {
        guard let url = cameraURL(printerIP: printerIP, accessCode: accessCode) else { return false }
        var request = URLRequest(url: url); request.timeoutInterval = 25
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            var message = ""
            for try await byte in bytes { if message.utf8.count < 2048 { message.append(Character(UnicodeScalar(byte))) } else { break } }
            throw ProxyError.http(http.statusCode, message)
        }
        var iterator = bytes.makeAsyncIterator()
        return try await iterator.next() != nil
    }

    public func files(provider: String, modelId: String) async throws -> [ModelFile] {
        let d = try await request("api/models/\(provider)/\(modelId)/files")
        return try JSONDecoder().decode([ModelFile].self, from: d)
    }

    /// User-facing slicing choices; nil leaves the profile default.
    public struct SliceOptions: Equatable, Sendable {
        public var layerHeight: Double?
        public var infill: Int?
        public var supports: Bool?
        public var walls: Int?
        public var bedType: String?
        public var colors: [String]?
        public var machine: String?
        public var advanced: [String: String]?
        public var customFilament: [String: ProfileValue]?
        public init(layerHeight: Double? = nil, infill: Int? = nil, supports: Bool? = nil, walls: Int? = nil,
                    bedType: String? = nil, colors: [String]? = nil, machine: String? = nil, advanced: [String: String]? = nil, customFilament: [String: ProfileValue]? = nil) {
            self.layerHeight = layerHeight; self.infill = infill; self.supports = supports; self.walls = walls
            self.bedType = bedType; self.colors = colors; self.machine = machine; self.advanced = advanced
            self.customFilament = customFilament
        }
    }

    struct JobBody: Encodable {
        let provider, model_id, file_id, file_name, title: String
        let filaments: [String]
        let layer_height: Double?
        let infill: Int?
        let supports: Bool?
        let walls: Int?
        let bed_type: String?
        let colors: [String]?
        let machine: String?
        let advanced: [String: String]?
        let custom_filament: [String: ProfileValue]?
    }

    public func createJob(model: ModelSummary, file: ModelFile, filaments: [String],
                          options: SliceOptions = .init()) async throws -> SliceJob {
        let body = JobBody(provider: model.provider, model_id: model.id, file_id: file.id,
                           file_name: file.name, title: model.title, filaments: filaments,
                           layer_height: options.layerHeight, infill: options.infill,
                           supports: options.supports, walls: options.walls,
                           bed_type: options.bedType, colors: options.colors, machine: options.machine ?? "Bambu Lab X1 Carbon 0.4 nozzle", advanced: options.advanced, custom_filament: options.customFilament)
        return try JSONDecoder().decode(SliceJob.self, from: try await request("api/jobs", method: "POST", body: body))
    }

    /// Slice a file from the phone (e.g. one downloaded from MakerWorld).
    /// A ZIP with several models throws `ProxyError.chooseFile`; call again with `member`.
    public func importFile(name: String, data: Data, filaments: [String], options: SliceOptions = .init(),
                           title: String = "", member: String = "", plate: Int = 1,
                           arrange: Bool = false) async throws -> SliceJob {
        var q: [URLQueryItem] = [.init(name: "filename", value: name), .init(name: "filaments", value: filaments.joined(separator: ","))]
        if let v = options.layerHeight { q.append(.init(name: "layer_height", value: String(v))) }
        if let v = options.infill { q.append(.init(name: "infill", value: String(v))) }
        if let v = options.supports { q.append(.init(name: "supports", value: v ? "true" : "false")) }
        if let v = options.walls { q.append(.init(name: "walls", value: String(v))) }
        if let v = options.bedType { q.append(.init(name: "bed_type", value: v)) }
        if let colors = options.colors { q.append(.init(name: "colors", value: colors.joined(separator: ","))) }
        if let machine = options.machine { q.append(.init(name: "machine", value: machine)) }
        if let advanced = options.advanced { q.append(.init(name: "advanced", value: String(decoding: try JSONEncoder().encode(advanced), as: UTF8.self))) }
        if let custom = options.customFilament { q.append(.init(name: "custom_filament", value: String(decoding: try JSONEncoder().encode(custom), as: UTF8.self))) }
        if !title.isEmpty { q.append(.init(name: "title", value: title)) }
        if !member.isEmpty { q.append(.init(name: "member", value: member)) }
        if plate != 1 { q.append(.init(name: "plate", value: String(plate))) }
        if arrange { q.append(.init(name: "arrange", value: "true")) }
        return try JSONDecoder().decode(SliceJob.self, from: try await upload("api/jobs/import", query: q, data: data))
    }

    public func inspect(name: String, data: Data, member: String = "") async throws -> ModelInspection {
        var q: [URLQueryItem] = [.init(name: "filename", value: name)]
        if !member.isEmpty { q.append(.init(name: "member", value: member)) }
        return try JSONDecoder().decode(ModelInspection.self, from: try await upload("api/models/inspect", query: q, data: data))
    }

    public struct Profiles: Codable, Sendable {
        public let filaments: [String]
    }

    public func profiles() async throws -> Profiles {
        try JSONDecoder().decode(Profiles.self, from: try await request("api/profiles"))
    }

    public func profile(kind: String, name: String) async throws -> Data {
        var c = URLComponents(url: baseURL.appendingPathComponent("api/profiles/\(kind)"), resolvingAgainstBaseURL: false)!
        c.percentEncodedPath = c.percentEncodedPath + "/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)
        var req = URLRequest(url: c.url!)
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 { throw ProxyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "") }
        return data
    }

    public struct MeshObject: Codable, Identifiable, Sendable {
        public struct Triangle: Codable, Sendable {
            public let v: [Int]
            public let color: Int
        }
        public let id: Int
        public let name: String
        public let vertices: [[Double]]
        public let triangles: [Triangle]
    }

    public func mesh(name: String, data: Data) async throws -> [MeshObject] {
        struct Reply: Decodable { let objects: [MeshObject] }
        return try JSONDecoder().decode(Reply.self, from: try await multipart("api/models/mesh", name: name, data: data)).objects
    }

    public func validateMesh(name: String, data: Data) async throws -> MeshReport {
        try JSONDecoder().decode(MeshReport.self, from: try await multipart("api/models/validate", name: name, data: data))
    }

    public func repairMesh(name: String, data: Data) async throws -> Data {
        try await multipart("api/models/repair", name: name, data: data)
    }

    public func paint(name: String, data: Data, colors: [Int: [Int: Int]], support: Bool = false) async throws -> Data {
        let encoded = try JSONEncoder().encode(colors)
        return try await multipart("api/models/paint", name: name, data: data, colors: String(decoding: encoded, as: UTF8.self),
                                   fields: ["support": support ? "true" : "false"])
    }

    public func transform(name: String, data: Data, edits: [Int: [String: Double]]) async throws -> Data {
        let encoded = try JSONEncoder().encode(edits)
        return try await multipart("api/models/transform", name: name, data: data, colors: String(decoding: encoded, as: UTF8.self), fieldName: "edits")
    }

    public func project(name: String, data: Data, operation: String, plate: Int = 1, source: Int = 1, object: Int = 0, title: String = "") async throws -> Data {
        try await multipart("api/models/project", name: name, data: data,
                            fields: ["operation": operation, "plate": String(plate), "source": String(source), "object_id": String(object), "name": title])
    }

    public struct GCodeComparison: Codable, Sendable {
        public struct Value: Codable, Identifiable, Sendable {
            public var id: String { key }
            public let key, label, left, right: String
        }
        public let values: [Value]
        public let startDiff, endDiff: String
        public let leftPlate, rightPlate: Int
        public let leftPlates, rightPlates: [Int]
        public let diagnostics: [String]?
        enum CodingKeys: String, CodingKey {
            case values, startDiff = "start_diff", endDiff = "end_diff", leftPlate = "left_plate", rightPlate = "right_plate",
                 leftPlates = "left_plates", rightPlates = "right_plates", diagnostics
        }
    }

    public struct PrinterTelemetry: Codable, Sendable {
        public let state: String
        public let job: String
        public let percent: Int
        public let received: Double?
    }

    public struct JournalCapture: Codable, Identifiable, Sendable {
        public let id: String
        public let stage: String
        public let date: Double
    }

    public func telemetry(serial: String) async throws -> PrinterTelemetry {
        try JSONDecoder().decode(PrinterTelemetry.self, from: try await request("api/printer/telemetry", query: [.init(name: "serial", value: serial)]))
    }

    public func capture(printerIP: String, accessCode: String) async throws -> Data {
        try await request("api/camera/snapshot", query: [.init(name: "ip", value: printerIP), .init(name: "code", value: accessCode)], timeout: 25)
    }

    public func journal(serial: String, job: String) async throws -> [JournalCapture] {
        try JSONDecoder().decode([JournalCapture].self, from: try await request("api/printer/journal",
            query: [.init(name: "serial", value: serial), .init(name: "job", value: job)]))
    }

    public func journalImage(serial: String, job: String, id: String) async throws -> Data {
        try await request("api/printer/journal/\(id)", query: [.init(name: "serial", value: serial), .init(name: "job", value: job)])
    }

    public func compare(leftName: String, left: Data, rightName: String, right: Data,
                        leftPlate: Int = 1, rightPlate: Int = 1) async throws -> GCodeComparison {
        let data = try await multipart("api/models/compare", name: leftName, data: left, second: (rightName, right),
                                       query: [.init(name: "left_plate", value: String(leftPlate)),
                                               .init(name: "right_plate", value: String(rightPlate))])
        return try JSONDecoder().decode(GCodeComparison.self, from: data)
    }

    private func multipart(_ path: String, name: String, data: Data, second: (String, Data)? = nil,
                           colors: String? = nil, query: [URLQueryItem] = [], fieldName: String = "colors", fields: [String: String] = [:]) async throws -> Data {
        var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var req = URLRequest(url: c.url!); req.httpMethod = "POST"; req.timeoutInterval = 300
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let boundary = "LANtern-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ key: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        func file(_ key: String, _ name: String, _ data: Data) {
            let safe = name.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8))
            body.append(data); body.append(Data("\r\n".utf8))
        }
        file(second == nil ? "file" : "left", name, data)
        if let second { file("right", second.0, second.1) }
        if let colors { field(fieldName, colors) }
        for (key, value) in fields { field(key, value) }
        body.append(Data("--\(boundary)--\r\n".utf8)); req.httpBody = body
        let (reply, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw ProxyError.http(http.statusCode, String(data: reply, encoding: .utf8) ?? "")
        }
        return reply
    }

    private func upload(_ path: String, query: [URLQueryItem], data: Data) async throws -> Data {
        do {
            return try await request(path, query: query, method: "POST", rawBody: data)
        } catch let ProxyError.http(409, body) {
            guard let names = Self.zipChoices(body) else { throw ProxyError.http(409, body) }
            throw ProxyError.chooseFile(names)
        }
    }

    /// Render of a sliced job's plate, as PNG.
    public func jobPreview(_ id: String) async throws -> Data { try await request("api/jobs/\(id)/preview") }
    public func jobResult(_ id: String) async throws -> Data { try await request("api/jobs/\(id)/result") }

    public struct Toolpath: Decodable, Sendable {
        public let layer: Int
        public let layers: Int
        public let heights: [Double]
        public let segments: [[ToolValue]]
        public enum ToolValue: Decodable, Sendable {
            case number(Double), text(String)
            public init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let value = try? c.decode(Double.self) { self = .number(value) } else { self = .text(try c.decode(String.self)) }
            }
            public var n: Double { if case .number(let v) = self { return v }; return 0 }
            public var s: String { if case .text(let v) = self { return v }; return "" }
        }
    }

    public func toolpath(_ id: String, layer: Int) async throws -> Toolpath {
        try JSONDecoder().decode(Toolpath.self, from: try await request("api/jobs/\(id)/toolpath",
                                                                       query: [.init(name: "layer", value: String(layer))]))
    }

    static func zipChoices(_ body: String) -> [String]? {
        struct Reply: Decodable { struct Detail: Decodable { let choose: [String] }; let detail: Detail }
        return (try? JSONDecoder().decode(Reply.self, from: Data(body.utf8)))?.detail.choose
    }

    public struct PrinterFileInfo: Codable, Sendable {
        public let filamentInfo: [FilamentUse]
        public let md5: String
        public let plate: Int?
        public let plates: [Int]?
        public let preview: Data?
        public let prediction: Int?
        public let weight: Double?
        public let warnings: [String]?
        public let outside: Bool?
        public let nozzleDiameter: String?
        public let bedType: String?
        enum CodingKeys: String, CodingKey {
            case filamentInfo = "filament_info", md5, plate, plates, preview, prediction, weight, warnings, outside, nozzleDiameter = "nozzle_diameter", bedType = "bed_type"
        }
    }

    /// Filaments and checksum of a sliced file on the printer, for reprints.
    public func printerFileInfo(printerIP: String, accessCode: String, path: String,
                                plate: Int? = nil) async throws -> PrinterFileInfo {
        var q: [URLQueryItem] = [.init(name: "path", value: path)]
        if let plate { q.append(.init(name: "plate", value: String(plate))) }
        let d = try await request("api/printer/file-info", query: q, method: "POST",
                                  body: PrinterBody(printer_ip: printerIP, access_code: accessCode))
        return try JSONDecoder().decode(PrinterFileInfo.self, from: d)
    }

    /// Objects on the plate of a sliced file, for skipping one mid-print.
    public func printObjects(printerIP: String, accessCode: String, path: String, plate: Int) async throws -> [PrintObject] {
        struct Reply: Decodable { let objects: [PrintObject] }
        let d = try await request("api/printer/objects",
                                  query: [.init(name: "path", value: path), .init(name: "plate", value: String(plate))],
                                  method: "POST", body: PrinterBody(printer_ip: printerIP, access_code: accessCode))
        return try JSONDecoder().decode(Reply.self, from: d).objects
    }

    /// Give the proxy a Live Activity push token ("start" or "update").
    /// Returns false when the proxy has no APNs key, so it can't send updates yet.
    @discardableResult
    public func registerPush(kind: String, token: String, serial: String = "") async throws -> Bool {
        struct Reply: Decodable { let enabled: Bool }
        let d = try await request("api/push/register", method: "POST", body: ["kind": kind, "token": token, "serial": serial])
        return try JSONDecoder().decode(Reply.self, from: d).enabled
    }

    func printerFileURL(_ endpoint: String, printerIP: String, accessCode: String, path: String) -> URL? {
        var c = URLComponents(url: baseURL.appendingPathComponent(endpoint), resolvingAgainstBaseURL: false)
        c?.queryItems = [.init(name: "ip", value: printerIP), .init(name: "code", value: accessCode),
                         .init(name: "path", value: path), .init(name: "token", value: token)]
        return c?.url
    }

    public func thumbnailURL(printerIP: String, accessCode: String, path: String) -> URL? {
        printerFileURL("api/printer/thumbnail", printerIP: printerIP, accessCode: accessCode, path: path)
    }

    public func downloadURL(printerIP: String, accessCode: String, path: String) -> URL? {
        printerFileURL("api/printer/download", printerIP: printerIP, accessCode: accessCode, path: path)
    }

    public struct HMSInfo: Codable, Sendable {
        public let ecode: String
        public let message: String
        public let wiki: String
        public let steps: [String]?
    }

    public func hms(attr: Int, code: Int) async throws -> HMSInfo {
        try JSONDecoder().decode(HMSInfo.self, from: try await request("api/hms/\(attr)/\(code)"))
    }

    public func job(_ id: String) async throws -> SliceJob {
        try JSONDecoder().decode(SliceJob.self, from: try await request("api/jobs/\(id)"))
    }

    struct UploadBody: Encodable { let printer_ip, access_code: String }

    public func upload(jobId: String, printerIP: String, accessCode: String) async throws -> UploadResult {
        let d = try await request("api/jobs/\(jobId)/upload", method: "POST",
                                  body: UploadBody(printer_ip: printerIP, access_code: accessCode))
        return try JSONDecoder().decode(UploadResult.self, from: d)
    }
}

struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ v: Encodable) { value = v }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

public extension Error {
    /// True when a request was abandoned by the app itself, which is not worth showing to the user.
    var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}
