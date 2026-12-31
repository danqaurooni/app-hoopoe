import Foundation

/// The local server's HTTP API: JSON in, JSON out, and server-sent events for answers.
struct API: Sendable {
    let base: URL
    let token: String

    func url(_ path: String) -> URL { URL(string: path, relativeTo: base)!.absoluteURL }

    func request(_ path: String, method: String = "GET", body: Any? = nil, timeout: Double = 120) -> URLRequest {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.setValue(token, forHTTPHeaderField: "X-Hoopoe-Token")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = timeout
        if let body { req.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        return req
    }

    static func detail(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8).map { String($0.prefix(300)) }
        }
        if let d = obj["detail"] as? String { return d }
        if let d = obj["detail"] { return "\(d)" }
        return nil
    }

    func data(_ path: String, method: String = "GET", body: Any? = nil, timeout: Double = 120) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: request(path, method: method, body: body, timeout: timeout))
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw HoopoeError.message(Self.detail(data) ?? "The server answered \(h.statusCode).")
        }
        if method != "GET", path.contains("/api/c") || path.contains("/api/p") || path.contains("/api/v") || path.contains("/api/m") {   // something ⌘Z may undo
            Task { @MainActor in await AppModel.live?.loadUndo() }
        }
        return data
    }

    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try JSONDecoder().decode(T.self, from: await data(path))
    }

    func send<T: Decodable>(_ path: String, method: String = "POST", body: Any? = nil, as type: T.Type = T.self) async throws -> T {
        try JSONDecoder().decode(T.self, from: await data(path, method: method, body: body))
    }

    @discardableResult
    func call(_ path: String, method: String = "POST", body: Any? = nil, timeout: Double = 120) async throws -> [String: Any] {
        let d = try await data(path, method: method, body: body, timeout: timeout)
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    func json(_ path: String) async throws -> Any {
        try JSONSerialization.jsonObject(with: await data(path))
    }

    /// One question's answer, as the server streams it: each event is a JSON object.
    func stream(_ path: String, body: [String: Any]) -> AsyncThrowingStream<[String: Any], Error> {
        let req: URLRequest = {
            var r = request(path, method: "POST", body: body)
            r.timeoutInterval = 1800
            return r
        }()
        return AsyncThrowingStream { cont in
            let task = Task {
                do {
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
                        var d = Data()
                        for try await b in bytes { d.append(b) }
                        throw HoopoeError.message(API.detail(d) ?? "The server answered \(h.statusCode).")
                    }
                    for try await line in bytes.lines {
                        guard line.hasPrefix("data: ") else { continue }
                        guard let d = String(line.dropFirst(6)).data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                            cont.yield(["type": "unreadable", "chars": line.count])   // said, not dropped (0.40.3)
                            continue
                        }
                        cont.yield(obj)
                    }
                    cont.finish()
                } catch {
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }
}

/// Decodes a Decodable from an already-parsed JSON value (an event's field).
func decodeJSON<T: Decodable>(_ value: Any?, as type: T.Type = T.self) -> T? {
    guard let value, JSONSerialization.isValidJSONObject(value) || value is [Any] || value is [String: Any],
          let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
}

extension String {
    var urlQuery: String { addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? self }
    var urlPath: String { addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? self }
}
