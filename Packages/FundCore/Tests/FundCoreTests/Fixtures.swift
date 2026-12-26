import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FundCore

// 以下数值均为测试构造值，只用于验证解析与计算规则，不代表真实行情。

enum Fixture {
    /// 按腾讯行情字段位构造一行 `v_sh513100="1~名称~代码~..."`。
    static func quoteLine(
        code: String = "513100",
        name: String = "纳指ETF",
        price: String = "2.142",
        iopv: String = "2.0500",
        nav: String = "2.0400",
        amountWan: String = "35210",
        fieldCount: Int = 88
    ) -> String {
        var fields = Array(repeating: "", count: fieldCount)
        let values: [Int: String] = [
            0: "1", 1: name, 2: code, 3: price, 4: "2.120", 5: "2.130",
            30: "20260105150003", 31: "0.022", 32: "1.04", 33: "2.150", 34: "2.118",
            35: "2.142/1643000/352100000", 36: "1643000", 37: amountWan, 38: "3.21",
            // 前面再放一个 CNY，验证取的是最后一个
            60: "CNY", 78: iopv, 79: "0.30", 80: "4.49", 81: nav, 82: "CNY",
        ]
        for (index, value) in values where index < fieldCount { fields[index] = value }
        let prefix = code.hasPrefix("5") ? "sh" : "sz"
        return "v_\(prefix)\(code)=\"\(fields.joined(separator: "~"))\";\n"
    }

    static func allQuotes(price: String = "2.142", excluding excluded: Set<String> = []) -> Data {
        gb18030(
            FundPool.all
                .filter { !excluded.contains($0.code) }
                .map { quoteLine(code: $0.code, price: price) }
                .joined()
        )
    }

    static func gb18030(_ text: String) -> Data {
        NSString(string: text).data(using: QuoteParser.encoding)!
    }

    static func card(_ code: String, premium: Double?) -> FundCard {
        var quote = Quote(code: code, name: "", time: "")
        quote.price = premium.map { 1 + $0 / 100 }
        quote.iopv = 1
        return FundCard(
            meta: EtfMeta(code: code, market: .sh, index: .sp500, name: "", company: "", fullName: ""),
            quote: quote
        )
    }

    static func shanghai(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)!
    }

    /// 从 `start` 起连续 n 天的日期字符串。
    static func days(from start: String, count: Int) -> [String] {
        let first = shanghai("\(start) 12:00:00")
        return (0..<count).map { ShanghaiTime.day(first.addingTimeInterval(Double($0) * 86400)) }
    }
}

/// 可编程的网络替身：按 URL 子串匹配返回结果，并记录请求。
final class StubTransport: HTTPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (URL) async throws -> HTTPResponse

    private let lock = NSLock()
    private var routes: [(match: String, handler: Handler)] = []
    private var log: [String] = []

    var requests: [String] { lock.withLock { log } }

    func count(_ match: String) -> Int { requests.filter { $0.contains(match) }.count }

    /// 后注册的规则优先。
    func on(_ match: String, _ handler: @escaping Handler) {
        lock.withLock { routes.insert((match, handler), at: 0) }
    }

    func on(_ match: String, json: String, status: Int = 200) {
        on(match, data: Data(json.utf8), status: status)
    }

    func on(_ match: String, data: Data, status: Int = 200) {
        on(match) { _ in HTTPResponse(status: status, body: data) }
    }

    func on(_ match: String, error: URLError.Code) {
        on(match) { _ in throw URLError(error) }
    }

    func get(_ url: URL) async throws -> HTTPResponse {
        let handler: Handler? = lock.withLock {
            log.append(url.absoluteString)
            return routes.first { url.absoluteString.contains($0.match) }?.handler
        }
        guard let handler else { throw URLError(.cannotFindHost) }
        return try await handler(url)
    }
}
