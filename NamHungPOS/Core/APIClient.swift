import Foundation
import Network

enum ServerPreset: String, CaseIterable, Identifiable {
    case remote = "https://pos.namhung.site"
    case mainDomain = "https://namhung.site"
    case tailscale = "https://100.113.97.94"
    case lan21Https = "https://192.168.1.21"
    case lan21 = "http://192.168.1.21:3000"
    case lan17 = "https://192.168.1.17"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .remote: return "POS (pos.namhung.site)"
        case .mainDomain: return "Web (namhung.site)"
        case .tailscale: return "Tailscale (100.113.97.94)"
        case .lan21Https: return "LAN .21 (HTTPS)"
        case .lan21: return "LAN .21 (:3000)"
        case .lan17: return "LAN .17 (HTTPS)"
        }
    }
}

enum APIError: LocalizedError {
    case invalidURL
    case serverError(String)
    case decodingError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Địa chỉ máy chủ không hợp lệ."
        case .serverError(let msg): return msg
        case .decodingError(let msg): return "Lỗi đọc dữ liệu: \(msg)"
        case .networkError(let msg): return "Không kết nối được máy chủ: \(msg)"
        }
    }
}

private final class PrivateLANSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let host = challenge.protectionSpace.host
        if APIClient.isPrivateOrLocalHost(host),
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    // Prevent HTTP 301/302 redirects from ever converting POST/PUT/DELETE into GET and dropping the JSON body!
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let orig = task.originalRequest,
              let origMethod = orig.httpMethod?.uppercased(),
              origMethod != "GET" && origMethod != "HEAD" else {
            completionHandler(request)
            return
        }
        var preserved = request
        preserved.httpMethod = origMethod
        preserved.httpBody = orig.httpBody
        if let headers = orig.allHTTPHeaderFields {
            for (k, v) in headers {
                preserved.setValue(v, forHTTPHeaderField: k)
            }
        }
        completionHandler(preserved)
    }
}

final class APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let aiSession: URLSession
    private let probeSession: URLSession
    private let sseSession: URLSession
    private let delegate = PrivateLANSessionDelegate()
    var onActiveBaseURLChanged: ((String) -> Void)?
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        return d
    }()

    static func isPrivateOrLocalHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("192.168.") || host.hasPrefix("10.") || host.hasPrefix("100.")
            || host == "localhost" || host == "127.0.0.1"
            || host.hasSuffix(".local") || host.hasSuffix(".ts.net") {
            return true
        }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    static func normalizeServerURL(_ raw: String) -> String {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if clean.isEmpty { return ServerPreset.remote.rawValue }
        let lower = clean.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            if lower.contains(":3000") {
                clean = "http://\(clean)"
            } else {
                clean = "https://\(clean)"
            }
        }
        return clean
    }

    var baseURL: String {
        get {
            let saved = UserDefaults.standard.string(forKey: "nh_ios_server_url")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return saved.isEmpty ? ServerPreset.remote.rawValue : APIClient.normalizeServerURL(saved)
        }
        set {
            let clean = APIClient.normalizeServerURL(newValue)
            UserDefaults.standard.set(clean, forKey: "nh_ios_server_url")
        }
    }

    var appRole: String {
        get { UserDefaults.standard.string(forKey: "nh_ios_role") ?? "admin" }
        set { UserDefaults.standard.set(newValue, forKey: "nh_ios_role") }
    }

    var adminToken: String {
        get { UserDefaults.standard.string(forKey: "nh_ios_admin_token") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "nh_ios_admin_token") }
    }

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)

        let aiCfg = URLSessionConfiguration.default
        aiCfg.timeoutIntervalForRequest = 90
        aiCfg.timeoutIntervalForResource = 120
        aiCfg.waitsForConnectivity = false
        self.aiSession = URLSession(configuration: aiCfg, delegate: delegate, delegateQueue: nil)

        let probeCfg = URLSessionConfiguration.ephemeral
        probeCfg.timeoutIntervalForRequest = 2.5
        probeCfg.timeoutIntervalForResource = 3.0
        probeCfg.waitsForConnectivity = false
        self.probeSession = URLSession(configuration: probeCfg, delegate: delegate, delegateQueue: nil)

        let sseCfg = URLSessionConfiguration.default
        sseCfg.timeoutIntervalForRequest = 120
        sseCfg.timeoutIntervalForResource = 3600
        sseCfg.waitsForConnectivity = true
        self.sseSession = URLSession(configuration: sseCfg, delegate: delegate, delegateQueue: nil)
    }

    /// Smart LAN <-> Tailscale failover order (zero port-forwarding needed!).
    private func failoverCandidates() -> [String] {
        let current = baseURL
        let ordered = [
            current,
            ServerPreset.remote.rawValue,       // https://pos.namhung.site (AdGuard LAN)
            ServerPreset.lan21Https.rawValue,   // https://192.168.1.21
            ServerPreset.lan21.rawValue,        // http://192.168.1.21:3000
            ServerPreset.tailscale.rawValue     // https://100.113.97.94 (Tailscale VPN)
        ]
        var unique: [String] = []
        for u in ordered {
            let norm = APIClient.normalizeServerURL(u)
            if !unique.contains(norm) {
                unique.append(norm)
            }
        }
        return unique
    }

    private func probeServerURL(_ candidate: String) async -> Bool {
        let root = candidate.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(root)/api/data-version") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(appRole, forHTTPHeaderField: "X-App-Role")
        do {
            let (data, response) = try await probeSession.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            return ct.contains("json") && data.count > 10
        } catch {
            return false
        }
    }

    /// Probes current server first (2.5s timeout); if unreachable, races LAN & Tailscale candidates in parallel
    /// and automatically switches `baseURL` to the first live server!
    func probeAndSwitchBestServer() async -> String? {
        let candidates = failoverCandidates()
        guard let primary = candidates.first else { return nil }
        if await probeServerURL(primary) {
            return primary
        }
        let alternates = Array(candidates.dropFirst())
        guard !alternates.isEmpty else { return nil }

        let winner: String? = await withTaskGroup(of: String?.self) { group in
            for cand in alternates {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return (await self.probeServerURL(cand)) ? cand : nil
                }
            }
            for await hit in group {
                if let live = hit {
                    group.cancelAll()
                    return live
                }
            }
            return nil
        }

        if let winner, winner != baseURL {
            baseURL = winner
            let callback = onActiveBaseURLChanged
            DispatchQueue.main.async {
                callback?(winner)
            }
        }
        return winner
    }

    func makeSSERequest(_ path: String) -> (URLSession, URLRequest)? {
        let root = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: "\(root)\(normalizedPath)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(appRole, forHTTPHeaderField: "X-App-Role")
        if !adminToken.isEmpty {
            req.setValue(adminToken, forHTTPHeaderField: "X-Admin-Token")
        }
        return (sseSession, req)
    }

    func resolvedImageURL(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        let path = raw.hasPrefix("/") ? raw : "/\(raw)"
        return URL(string: "\(baseURL)\(path)")
    }

    private func buildRequest(path: String, method: String = "GET", body: Data? = nil, overrideBase: String? = nil) throws -> URLRequest {
        let root = (overrideBase ?? baseURL).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: "\(root)\(normalizedPath)") else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(appRole, forHTTPHeaderField: "X-App-Role")
        if !adminToken.isEmpty {
            req.setValue(adminToken, forHTTPHeaderField: "X-Admin-Token")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func validateWriteResponse(req: URLRequest, http: HTTPURLResponse, data: Data, validateJSONBody: Bool) throws {
        let method = (req.httpMethod ?? "GET").uppercased()
        guard method != "GET" && method != "HEAD" else { return }

        if let reqHost = req.url?.host?.lowercased(),
           let finalHost = http.url?.host?.lowercased(),
           reqHost != finalHost {
            throw APIError.serverError("Kết nối bị chuyển hướng sang máy chủ khác (\(finalHost)). Dữ liệu CHƯA được lưu!")
        }
        if let reqPath = req.url?.path, reqPath.hasPrefix("/api/"),
           let finalPath = http.url?.path, !finalPath.hasPrefix("/api/") {
            throw APIError.serverError("Máy chủ chuyển hướng sai đường dẫn (\(finalPath)). Dữ liệu CHƯA được lưu!")
        }
        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !ct.contains("json") {
            throw APIError.serverError("Máy chủ không trả về dữ liệu POS hợp lệ (nhận \(ct.isEmpty ? "không rõ" : ct)). Dữ liệu CHƯA được lưu!")
        }
        if validateJSONBody {
            guard let jsonObj = try? JSONSerialization.jsonObject(with: data) else {
                throw APIError.serverError("Phản hồi xác nhận lưu không hợp lệ. Vui lòng kiểm tra lại kết nối máy chủ!")
            }
            if let dict = jsonObj as? [String: Any] {
                if let errMsg = dict["error"] as? String, !errMsg.isEmpty {
                    throw APIError.serverError(errMsg)
                }
                if let okFlag = dict["ok"] as? Bool, !okFlag {
                    let msg = (dict["message"] as? String) ?? "Máy chủ từ chối thao tác lưu dữ liệu"
                    throw APIError.serverError(msg)
                }
            }
        }
    }

    func downloadFile(from url: URL) async throws -> (URL, URLResponse) {
        return try await session.download(from: url)
    }

    /// Fetches binary content (such as Zalo queue preview PNGs) through the private-LAN TLS delegate + auto-failover.
    func requestBinary(_ path: String) async throws -> Data {
        var req = try buildRequest(path: path, method: "GET")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let firstErr {
            if canSafelyRetryOnFailover(method: "GET", error: firstErr),
               let switched = await probeAndSwitchBestServer(),
               var retryReq = try? buildRequest(path: path, method: "GET", overrideBase: switched) {
                retryReq.setValue("*/*", forHTTPHeaderField: "Accept")
                (data, response) = try await session.data(for: retryReq)
            } else {
                throw APIError.networkError(firstErr.localizedDescription)
            }
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw APIError.serverError("Không tải được dữ liệu (HTTP \(code))")
        }
        return data
    }

    private func sessionForPath(_ path: String) -> URLSession {
        let p = path.hasPrefix("/") ? path : "/\(path)"
        if p.hasPrefix("/api/ai/") || p.hasPrefix("/api/pos-ghitay/ocr") || p.hasPrefix("/api/remote-print/") || p == "/api/invoices" {
            return aiSession
        }
        return session
    }

    /// Only failover-retry mutating requests (POST/PUT/DELETE) when the socket failed BEFORE reaching the server.
    /// Never retry a POST on `.timedOut` or `.networkConnectionLost` (otherwise AI parse / PO / invoice runs twice!).
    private func canSafelyRetryOnFailover(method: String, error: Error) -> Bool {
        let upper = method.uppercased()
        if upper == "GET" || upper == "HEAD" { return true }
        guard let urlErr = error as? URLError else { return false }
        switch urlErr.code {
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    func request<T: Decodable>(_ path: String, method: String = "GET", body: Encodable? = nil, overrideBase: String? = nil) async throws -> T {
        let bodyData: Data?
        if let body {
            bodyData = try JSONEncoder().encode(AnyEncodable(body))
        } else {
            bodyData = nil
        }
        let req = try buildRequest(path: path, method: method, body: bodyData, overrideBase: overrideBase)
        let activeSession = sessionForPath(path)
        let data: Data
        let response: URLResponse
        var usedReq = req
        do {
            (data, response) = try await activeSession.data(for: req)
        } catch let firstErr {
            // Auto-failover LAN <-> Tailscale transparently only when safe to retry
            if overrideBase == nil,
               canSafelyRetryOnFailover(method: method, error: firstErr),
               let switched = await probeAndSwitchBestServer(),
               let retryReq = try? buildRequest(path: path, method: method, body: bodyData, overrideBase: switched) {
                do {
                    usedReq = retryReq
                    (data, response) = try await activeSession.data(for: retryReq)
                } catch {
                    throw APIError.networkError(error.localizedDescription)
                }
            } else {
                throw APIError.networkError(firstErr.localizedDescription)
            }
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Phản hồi không hợp lệ")
        }
        if !(200...299).contains(http.statusCode) {
            if let errObj = try? decoder.decode(APIErrorPayload.self, from: data),
               let msg = errObj.error ?? errObj.message, !msg.isEmpty {
                throw APIError.serverError(msg)
            }
            throw APIError.serverError("Lỗi máy chủ HTTP \(http.statusCode)")
        }
        try validateWriteResponse(req: usedReq, http: http, data: data, validateJSONBody: false)
        // Decode JSON off the Main Thread so large payloads (7,500+ products / invoices) never freeze UI!
        do {
            return try await Task.detached(priority: .userInitiated) {
                try JSONDecoder().decode(T.self, from: data)
            }.value
        } catch {
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    func requestRaw(_ path: String, method: String = "POST", body: [String: Any]? = nil) async throws -> Data {
        let bodyData = body != nil ? try JSONSerialization.data(withJSONObject: body!) : nil
        let req = try buildRequest(path: path, method: method, body: bodyData)
        let activeSession = sessionForPath(path)
        let data: Data
        let response: URLResponse
        var usedReq = req
        do {
            (data, response) = try await activeSession.data(for: req)
        } catch let firstErr {
            if canSafelyRetryOnFailover(method: method, error: firstErr),
               let switched = await probeAndSwitchBestServer(),
               let retryReq = try? buildRequest(path: path, method: method, body: bodyData, overrideBase: switched) {
                do {
                    usedReq = retryReq
                    (data, response) = try await activeSession.data(for: retryReq)
                } catch {
                    throw APIError.networkError(error.localizedDescription)
                }
            } else {
                throw APIError.networkError(firstErr.localizedDescription)
            }
        }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("Phản hồi không hợp lệ")
        }
        if !(200...299).contains(http.statusCode) {
            if let errObj = try? decoder.decode(APIErrorPayload.self, from: data),
               let msg = errObj.error ?? errObj.message, !msg.isEmpty {
                throw APIError.serverError(msg)
            }
            throw APIError.serverError("Lỗi máy chủ HTTP \(http.statusCode)")
        }
        try validateWriteResponse(req: usedReq, http: http, data: data, validateJSONBody: true)
        return data
    }

    // MARK: - Direct TCP 9100 TSPL Label Print (74x22mm Dual Thermal Label)

    func printSimpleTSPLLabel(host: String, port: Int, name: String, code: String, priceText: String, copies: Int = 1) async throws {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, port > 0, port <= 65535 else {
            throw APIError.serverError("Địa chỉ máy in tem không hợp lệ")
        }
        let asciiName = NHFormat.normalizeVN(name).uppercased().replacingOccurrences(of: "\"", with: "'")
        let line1 = String(asciiName.prefix(22))
        let line2 = asciiName.count > 22 ? String(asciiName.dropFirst(22).prefix(22)) : ""
        let safeCode = code.replacingOccurrences(of: "\"", with: "")
        let safePrice = NHFormat.normalizeVN(priceText).replacingOccurrences(of: "\"", with: "")

        let tspl = """
        SIZE 74 mm, 22 mm\r
        GAP 2 mm, 0 mm\r
        DIRECTION 1\r
        DENSITY 12\r
        SPEED 4\r
        CLS\r
        TEXT 18,12,"2",0,1,1,"\(line1)"\r
        \(line2.isEmpty ? "" : "TEXT 18,36,\"2\",0,1,1,\"\(line2)\"\r\n")BARCODE 18,62,"128",52,1,0,2,2,"\(safeCode)"\r
        TEXT 18,136,"3",0,1,1,"\(safePrice)"\r
        PRINT \(max(1, copies)),1\r
        """

        guard let payload = tspl.data(using: .ascii) else {
            throw APIError.serverError("Không tạo được lệnh in tem TSPL")
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let endpointHost = NWEndpoint.Host(cleanHost)
            guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
                cont.resume(throwing: APIError.serverError("Cổng máy in không hợp lệ"))
                return
            }
            let conn = NWConnection(host: endpointHost, port: endpointPort, using: .tcp)
            var finished = false
            let finishOnce: (Result<Void, Error>) -> Void = { result in
                guard !finished else { return }
                finished = true
                conn.cancel()
                switch result {
                case .success: cont.resume()
                case .failure(let err): cont.resume(throwing: err)
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: payload, completion: .contentProcessed { sendErr in
                        if let sendErr {
                            finishOnce(.failure(APIError.networkError(sendErr.localizedDescription)))
                        } else {
                            finishOnce(.success(()))
                        }
                    })
                case .failed(let err):
                    finishOnce(.failure(APIError.networkError("Không kết nối được máy in \(cleanHost):\(port) (\(err.localizedDescription))")))
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                finishOnce(.failure(APIError.networkError("Hết thời gian kết nối máy in \(cleanHost):\(port)")))
            }
        }
    }
}

private struct AnyEncodable: Encodable {
    private let encodeClosure: (Encoder) throws -> Void
    init(_ wrapped: Encodable) {
        self.encodeClosure = wrapped.encode
    }
    func encode(to encoder: Encoder) throws {
        try encodeClosure(encoder)
    }
}
