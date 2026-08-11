import Foundation

private final class Locked<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

public struct OpenCodeServerConfig: Codable, Sendable {
    public var hostname: String
    public var port: Int
    public var username: String
    public var password: String

    public init(hostname: String = "127.0.0.1", port: Int = 4096, username: String = "opencode", password: String = "") {
        self.hostname = hostname
        self.port = port
        self.username = username
        self.password = password
    }

    public var baseURL: String {
        "http://\(hostname):\(port)"
    }
}

public final class OpenCodeServerClient: @unchecked Sendable {
    public var config: OpenCodeServerConfig
    public private(set) var connected = false

    private let session: URLSession
    private let queue: DispatchQueue

    public init(
        config: OpenCodeServerConfig = OpenCodeServerConfig(),
        queue: DispatchQueue = DispatchQueue(label: "opencode.server", qos: .utility)
    ) {
        self.config = config
        self.queue = queue
        self.session = URLSession(configuration: .ephemeral)
    }

    public func checkHealth() -> Bool {
        guard let url = URL(string: "\(config.baseURL)/global/health") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 5)
        applyAuth(&req)
        let semaphore = DispatchSemaphore(value: 0)
        let ok = Locked(false)
        session.dataTask(with: req) { data, resp, error in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                ok.value = true
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 5)
        connected = ok.value
        return ok.value
    }

    private func applyAuth(_ req: inout URLRequest) {
        let credentials = "\(config.username):\(config.password)"
        if let data = credentials.data(using: .utf8) {
            let base64 = data.base64EncodedString()
            req.setValue("Basic \(base64)", forHTTPHeaderField: "Authorization")
        }
    }
}
