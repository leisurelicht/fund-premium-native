import Foundation

public enum FundAPIError: Error, Equatable, Sendable {
    /// HTTP 非 200，或响应体不是约定的格式。
    case badResponse(label: String, status: Int)
    case timeout(label: String)
    case transport(label: String, reason: String)
    /// 响应正常但没有可用数据，关联值即展示文案。
    case noData(String)

    /// 面向用户的说明，与源项目 `buildErrorMessage` 一致。
    public var userMessage: String {
        switch self {
        case .badResponse, .timeout, .transport: "网络请求失败，请检查网络后重试"
        case .noData(let message): message
        }
    }

    static func message(for error: Error) -> String {
        (error as? FundAPIError)?.userMessage ?? "未知错误"
    }
}
