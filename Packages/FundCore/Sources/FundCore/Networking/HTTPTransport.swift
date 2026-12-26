import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResponse: Sendable {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// 网络出口。生产环境使用 `URLSessionTransport`，单元测试注入替身。
public protocol HTTPTransport: Sendable {
    func get(_ url: URL) async throws -> HTTPResponse
}

public struct URLSessionTransport: HTTPTransport {
    public static let timeout: TimeInterval = 15

    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    public func get(_ url: URL) async throws -> HTTPResponse {
        let (data, response) = try await session.data(from: url)
        return HTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}
