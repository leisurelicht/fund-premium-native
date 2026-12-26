import Foundation
import XCTest
@testable import FundCore

final class FundAPITests: XCTestCase {
    private let stub = StubTransport()
    private var api: FundAPI { FundAPI(transport: stub) }
    private let fund = FundPool.find("513100")!

    private func assertThrows<T>(
        _ expected: FundAPIError, line: UInt = #line, _ operation: () async throws -> T
    ) async {
        do {
            _ = try await operation()
            XCTFail("应当抛出错误", line: line)
        } catch {
            XCTAssertEqual(error as? FundAPIError, expected, line: line)
        }
    }

    // MARK: 腾讯

    func testQuotesUseSingleBatchRequest() async throws {
        stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        let quotes = try await api.quotes(for: FundPool.all)
        XCTAssertEqual(quotes.count, 19)
        XCTAssertEqual(stub.requests.count, 1)
        XCTAssertTrue(stub.requests[0].hasPrefix("https://qt.gtimg.cn/q=sh513100,sz159501,"))
    }

    func testKlinePrefersQfqdayAndToleratesMixedCells() async throws {
        stub.on("fqkline", json: """
        {"code":0,"data":{"sh513100":{
          "day":[["2020-01-01","9","9","9","9","9"]],
          "qfqday":[["2026-01-05","2.130","2.142","2.150","2.118","164300.000"],
                    ["2026-01-06",2.14,2.15,2.16,2.13,100,{"cqr":"2026-01-06"}],
                    ["2026-01-07","bad"]]}}}
        """)
        let klines = try await api.klines(for: fund)
        XCTAssertEqual(klines, [
            Kline(date: "2026-01-05", open: 2.13, close: 2.142, high: 2.15, low: 2.118, volume: 164300),
            Kline(date: "2026-01-06", open: 2.14, close: 2.15, high: 2.16, low: 2.13, volume: 100),
            Kline(date: "2026-01-07", open: 0, close: 0, high: 0, low: 0, volume: 0),
        ])
        XCTAssertEqual(
            stub.requests, ["https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=sh513100,day,,,250,qfq"]
        )
    }

    func testKlineFallsBackToDay() async throws {
        stub.on("fqkline", json: #"{"code":0,"data":{"sh513100":{"day":[["2026-01-05","1","2","3","0.5","9"]]}}}"#)
        let klines = try await api.klines(for: fund)
        XCTAssertEqual(klines.map(\.close), [2])
    }

    func testKlineEmptyVariants() async {
        for json in [
            #"{"code":1,"data":{"sh513100":{"day":[["2026-01-05","1","2","3","1","9"]]}}}"#,
            #"{"code":0,"data":{}}"#, #"{"code":0,"data":[]}"#, #"{"code":0,"data":{"sh513100":{"qfqday":[]}}}"#,
        ] {
            stub.on("fqkline", json: json)
            await assertThrows(.noData("K线数据为空")) { try await api.klines(for: fund) }
        }
    }

    // MARK: QDII Lens

    func testRankings() async throws {
        stub.on("/rankings/premiums?index=nasdaq-100", json: """
        {"data":[
          {"fund":{"code":"513100"},"rules":[{"action":"redeem","status":"open"},{"action":"create","status":"suspended"}]},
          {"fund":{"code":""},"quote":{"code":"159501"},"rules":[{"action":"create_cash","status":"limited"}]},
          {"quote":{"code":"513300"}},
          {"rules":[]}, null, 5
        ]}
        """)
        let items = try await api.rankings(index: .nasdaq100)
        XCTAssertEqual(items.map(\.code), ["513100", "159501", "513300"])
        XCTAssertEqual(items.map { FundMath.subscriptionStatus(from: $0.rules) }, [.suspended, .limited, nil])
    }

    func testFundQuoteToleratesNullMissingAndWrongTypes() async throws {
        stub.on("/funds/513100/quote", json: """
        {"data":{"market_price":2.1,"nav":null,"iopv":"2.0","price_change_pct":-0.5,
        "indicative_premium_pct":3.2,"prev_close":2,"turnover_cny":352100000,"trading_date":"2026-01-05"}}
        """)
        let quote = try await api.fundQuote(code: "513100")
        XCTAssertEqual(quote, FundQuote(
            marketPrice: 2.1, nav: nil, iopv: nil, priceChangePct: -0.5, indicativePremiumPct: 3.2,
            officialNavPremiumPct: nil, prevClose: 2, turnoverCny: 352_100_000, tradingDate: "2026-01-05"
        ))
    }

    func testNavHistorySkipsInvalidRows() async throws {
        stub.on("/nav-history", json: """
        {"data":[{"valuation_date":"2026-01-05","nav":2.04},{"valuation_date":"2026-01-06","nav":null},
        {"nav":2},{"valuation_date":"2026-01-07","nav":"2.1"}]}
        """)
        let points = try await api.navHistory(code: "513100")
        XCTAssertEqual(points, [NavPoint(date: "2026-01-05", nav: 2.04)])

        stub.on("/nav-history", json: #"{"data":[]}"#)
        await assertThrows(.noData("QDII Lens 净值数据为空")) { try await api.navHistory(code: "513100") }
    }

    func testPremiumHistoryPrefersIndicative() async throws {
        stub.on("/premium-history?range=1y", json: """
        {"data":[
          {"trading_date":"2026-01-05","indicative_premium_pct":1.5,"official_nav_premium_pct":2,"close_price":2.1,"nav":2,"iopv":2.05},
          {"trading_date":"2026-01-06","indicative_premium_pct":null,"official_nav_premium_pct":-0.4},
          {"trading_date":"2026-01-07"},
          {"indicative_premium_pct":9}
        ]}
        """)
        let points = try await api.premiumHistory(code: "513100")
        XCTAssertEqual(points.map(\.premium), [1.5, -0.4, nil])
        XCTAssertEqual(points.first?.closePrice, 2.1)
        XCTAssertEqual(points.first?.iopv, 2.05)
    }

    func testPremiumTrendFallbacks() async throws {
        stub.on("/indices/sp-500/premium-trend?days=90", json: """
        {"data":[
          {"trading_date":"2026-01-05","median_indicative_premium_pct":1.2,"median_official_nav_premium_pct":3,"sample_size":4},
          {"trading_date":"2026-01-06","median_official_nav_premium_pct":-0.3,"sample_size":0,"official_sample_size":3},
          {"trading_date":"2026-01-07"}
        ]}
        """)
        let points = try await api.premiumTrend(index: .sp500)
        XCTAssertEqual(points, [
            TrendPoint(date: "2026-01-05", median: 1.2, sample: 4),
            TrendPoint(date: "2026-01-06", median: -0.3, sample: 3),
        ])
    }

    func testBenchmark() async throws {
        stub.on("/indices/dow-jones/benchmark", json: """
        {"data":{"points":[{"trading_date":"2026-01-05","close":480.5},{"trading_date":"2026-01-06","close":0},{"close":1}]}}
        """)
        let points = try await api.benchmark(index: .dowJones)
        XCTAssertEqual(points, [ClosePoint(date: "2026-01-05", close: 480.5)])

        stub.on("/benchmark", json: #"{"data":{"points":[]}}"#)
        await assertThrows(.noData("QDII Lens 基准数据为空")) { try await api.benchmark(index: .dowJones) }
    }

    func testFeeRequiresCompleteNumericBreakdown() async throws {
        for fund in [
            #"{}"#, #"{"fees":[]}"#, #"{"fees":"bad"}"#,
            #"{"fees":[null,{}]}"#, #"{"fees":[{"rate_pct":null}]}"#,
            #"{"fees":[{"rate_pct":"0"}]}"#, #"{"fees":[{"rate_pct":-1}]}"#,
            #"{"fees":[{"rate_pct":0.6},{"rate_pct":null}]}"#,
            #"{"fees":[{"rate_pct":0},false]}"#
        ] {
            stub.on("/funds/513100", json: #"{"data":{"fund":\#(fund)}}"#)
            await assertThrows(.noData("QDII Lens 基金详情数据为空")) { try await api.totalFee(code: "513100") }
        }
        stub.on("/funds/513100", json: #"{"data":{"fund":{"fees":[{"rate_pct":0}]}}}"#)
        let zero = try await api.totalFee(code: "513100")
        XCTAssertEqual(FundFormat.fee(zero), "0.00%")
        XCTAssertEqual(FundFormat.fee(0.001), "<0.01%")
    }

    func testFeeSumsAllRates() async throws {
        stub.on("/funds/513100", json: """
        {"data":{"fund":{"fees":[{"rate_pct":0.6},{"rate_pct":0.2}]}}}
        """)
        let fee = try await api.totalFee(code: "513100")
        XCTAssertEqual(FundFormat.plainPercent(fee), "0.80%")

        stub.on("/funds/513100", json: #"{"data":{}}"#)
        await assertThrows(.noData("QDII Lens 基金详情数据为空")) { try await api.totalFee(code: "513100") }
    }

    // MARK: 错误映射

    func testErrorMapping() async {
        stub.on("qt.gtimg.cn", error: .timedOut)
        await assertThrows(.timeout(label: "行情")) { try await api.quotes(for: [fund]) }

        stub.on("qt.gtimg.cn", data: Data(), status: 503)
        await assertThrows(.badResponse(label: "行情", status: 503)) { try await api.quotes(for: [fund]) }

        stub.on("qt.gtimg.cn", data: Data("v_pv_none_match=\"1\";".utf8))
        await assertThrows(.noData("行情数据为空")) { try await api.quotes(for: [fund]) }

        stub.on("/quote", json: "<html>502</html>")
        await assertThrows(.badResponse(label: "QDII Lens 报价", status: 200)) {
            try await api.fundQuote(code: "513100")
        }

        stub.on("/premium-history", json: #"{"data":{"oops":1}}"#)
        await assertThrows(.noData("QDII Lens 溢价历史数据异常")) { try await api.premiumHistory(code: "513100") }

        stub.on("qt.gtimg.cn", error: .notConnectedToInternet)
        do {
            _ = try await api.quotes(for: [fund])
            XCTFail("应当抛出错误")
        } catch {
            XCTAssertEqual(FundAPIError.message(for: error), "网络请求失败，请检查网络后重试")
        }
    }

    func testCancellationIsNotReportedAsFailure() async {
        stub.on("qt.gtimg.cn", error: .cancelled)
        do {
            _ = try await api.quotes(for: [fund])
            XCTFail("应当抛出错误")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testUserMessages() {
        let network = "网络请求失败，请检查网络后重试"
        XCTAssertEqual(FundAPIError.timeout(label: "").userMessage, network)
        XCTAssertEqual(FundAPIError.badResponse(label: "", status: 500).userMessage, network)
        XCTAssertEqual(FundAPIError.noData("行情数据为空").userMessage, "行情数据为空")
    }

    func testTimeoutIsFifteenSeconds() {
        XCTAssertEqual(URLSessionTransport.timeout, 15)
    }
}
