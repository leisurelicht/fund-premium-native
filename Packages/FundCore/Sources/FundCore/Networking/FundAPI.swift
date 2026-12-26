import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 腾讯行情（实时 / 日K）+ QDII Lens（报价 / 净值 / 溢价 / 费率 / 申购状态）。
public struct FundAPI: Sendable {
    private static let quoteBase = "https://qt.gtimg.cn/q="
    private static let klineBase = "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get"
    private static let qdiiBase = "https://qdiilens.com/v1"

    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionTransport()) {
        self.transport = transport
    }

    // MARK: 腾讯

    public func quotes(for funds: [EtfMeta]) async throws -> [Quote] {
        let label = "行情"
        let response = try await get(label, Self.quoteBase + funds.map(\.symbol).joined(separator: ","))
        guard let text = QuoteParser.decode(response.body) else {
            throw FundAPIError.badResponse(label: label, status: response.status)
        }
        // 同一代码可能重复返回。先选出本批最新有效价，再由各 store 与历史时间比较。
        let priced = QuoteParser.parse(text).filter { $0.price != nil }
        let newest = Dictionary(priced.map { ($0.code, $0) }, uniquingKeysWith: { first, next in
            (first.timestamp ?? "") > (next.timestamp ?? "") ? first : next
        })
        let quotes = funds.compactMap { newest[$0.code] }
        if quotes.isEmpty { throw FundAPIError.noData("行情数据为空") }
        return quotes
    }

    public func klines(for fund: EtfMeta, count: Int = 250) async throws -> [Kline] {
        let payload: KlinePayload = try await json(
            "K线", Self.klineBase + "?param=\(fund.symbol),day,,,\(count),qfq"
        )
        guard payload.code == 0, let rows = payload.nodes[fund.symbol]?.rows, !rows.isEmpty else {
            throw FundAPIError.noData("K线数据为空")
        }
        return rows.map(Kline.init(cells:))
    }

    // MARK: QDII Lens

    public func rankings(index: IndexSlug) async throws -> [RankingItem] {
        let payload: ListPayload<RankingRow> = try await qdii("排行", "/rankings/premiums?index=\(index.rawValue)")
        guard let rows = payload.data else { throw FundAPIError.noData("QDII Lens 排行数据为空") }
        return rows
            .filter { !$0.code.isEmpty }
            .map { RankingItem(code: $0.code, rules: $0.rules) }
    }

    public func fundQuote(code: String) async throws -> FundQuote {
        let payload: ObjectPayload<FundQuoteRow> = try await qdii("报价", "/funds/\(code)/quote")
        guard let row = payload.data, row.code == nil || row.code == code, row.quote.marketPrice != nil else {
            throw FundAPIError.noData("QDII Lens 报价数据为空")
        }
        return row.quote
    }

    public func navHistory(code: String) async throws -> [NavPoint] {
        let payload: ListPayload<NavRow> = try await qdii("净值", "/funds/\(code)/nav-history")
        let points = (payload.data ?? []).compactMap(\.point)
        if points.isEmpty { throw FundAPIError.noData("QDII Lens 净值数据为空") }
        return points
    }

    public func premiumHistory(code: String, range: String = "1y") async throws -> [PremiumPoint] {
        let payload: ListPayload<PremiumRow> = try await qdii("溢价历史", "/funds/\(code)/premium-history?range=\(range)")
        guard let rows = payload.data else { throw FundAPIError.noData("QDII Lens 溢价历史数据异常") }
        return rows.compactMap(\.point)
    }

    public func premiumTrend(index: IndexSlug, days: Int = 90) async throws -> [TrendPoint] {
        let payload: ListPayload<TrendRow> = try await qdii(
            "溢价趋势", "/indices/\(index.rawValue)/premium-trend?days=\(days)"
        )
        guard let rows = payload.data else { throw FundAPIError.noData("QDII Lens 溢价趋势数据异常") }
        return rows.compactMap(\.point)
    }

    public func benchmark(index: IndexSlug) async throws -> [ClosePoint] {
        let payload: ObjectPayload<BenchmarkBody> = try await qdii("基准", "/indices/\(index.rawValue)/benchmark")
        guard let rows = payload.data?.points, !rows.isEmpty else {
            throw FundAPIError.noData("QDII Lens 基准数据为空")
        }
        return rows.compactMap(\.point)
    }

    /// 各项费率之和（管理费 + 托管费），单位 %。
    public func totalFee(code: String) async throws -> Double {
        let payload: ObjectPayload<FundDetailBody> = try await qdii("基金详情", "/funds/\(code)")
        guard let fees = payload.data?.fund?.fees, !fees.isEmpty,
              fees.allSatisfy({ $0.ratePct.isFinite && $0.ratePct >= 0 }) else {
            throw FundAPIError.noData("QDII Lens 基金详情数据为空")
        }
        let sum = fees.reduce(0.0) { $0 + $1.ratePct }
        guard sum.isFinite else { throw FundAPIError.noData("QDII Lens 费率无效") }
        return sum
    }

    // MARK: 请求

    private func qdii<T: Decodable>(_ label: String, _ path: String) async throws -> T {
        try await json("QDII Lens \(label)", Self.qdiiBase + path)
    }

    private func json<T: Decodable>(_ label: String, _ url: String) async throws -> T {
        let response = try await get(label, url)
        do {
            return try JSONDecoder().decode(T.self, from: response.body)
        } catch {
            throw FundAPIError.badResponse(label: label, status: response.status)
        }
    }

    private func get(_ label: String, _ address: String) async throws -> HTTPResponse {
        guard let url = URL(string: address) else {
            throw FundAPIError.transport(label: label, reason: "无效地址")
        }
        try Task.checkCancellation()
        let response: HTTPResponse
        do {
            response = try await transport.get(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw FundAPIError.timeout(label: label)
        } catch {
            throw FundAPIError.transport(label: label, reason: error.localizedDescription)
        }
        guard response.status == 200 else {
            throw FundAPIError.badResponse(label: label, status: response.status)
        }
        return response
    }
}
