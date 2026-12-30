import Foundation

public struct ModelSummary: Codable, Identifiable, Hashable, Sendable {
    public let provider: String
    public let id: String
    public let title: String
    public let author: String?
    public let thumbnail: String?
    public let url: String?
    public let likes: Int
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
}

public struct SliceJob: Codable, Sendable {
    public let id: String
    public let state: String
    public let error: String?
    public let title: String
    public let filaments: [String]
    public let filamentInfo: [FilamentUse]
    enum CodingKeys: String, CodingKey { case id, state, error, title, filaments, filamentInfo = "filament_info" }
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
        public var errorDescription: String? {
            if case let .http(code, msg) = self { return "Proxy error \(code): \(msg)" }
            return nil
        }
    }

    func request(_ path: String, query: [URLQueryItem] = [], method: String = "GET", body: Encodable? = nil) async throws -> Data {
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = 60
        if !token.isEmpty { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw ProxyError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    public func search(_ q: String, page: Int = 1) async throws -> [ModelSummary] {
        let d = try await request("api/search", query: [.init(name: "q", value: q), .init(name: "page", value: String(page))])
        return try JSONDecoder().decode([ModelSummary].self, from: d)
    }

    public func files(provider: String, modelId: String) async throws -> [ModelFile] {
        let d = try await request("api/models/\(provider)/\(modelId)/files")
        return try JSONDecoder().decode([ModelFile].self, from: d)
    }

    struct JobBody: Encodable {
        let provider, model_id, file_id, file_name, title: String
        let filaments: [String]
    }

    public func createJob(model: ModelSummary, file: ModelFile, filaments: [String]) async throws -> SliceJob {
        let body = JobBody(provider: model.provider, model_id: model.id, file_id: file.id,
                           file_name: file.name, title: model.title, filaments: filaments)
        return try JSONDecoder().decode(SliceJob.self, from: try await request("api/jobs", method: "POST", body: body))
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
