import Foundation
import XCTest
@testable import FundCore

/// 访问真实接口，核对上游格式是否仍与解析规则一致。默认跳过：
/// `FUND_LIVE_TESTS=1 swift test --package-path Packages/FundCore --filter LiveAPITests`
final class LiveAPITests: XCTestCase {
    private let api = FundAPI()

    override func setUpWithError() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FUND_LIVE_TESTS"] == "1", "设置 FUND_LIVE_TESTS=1 以访问真实接口"
        )
    }

    func testQuotes() async throws {
        let quotes = try await api.quotes(for: FundPool.all)
        XCTAssertEqual(Set(quotes.map(\.code)), Set(FundPool.all.map(\.code)))
        for quote in quotes {
            XCTAssertNotNil(quote.price, quote.code)
            XCTAssertNotNil(quote.reference.value, quote.code)
            XCTAssertFalse(quote.name.isEmpty, quote.code)
        }
    }

    func testKline() async throws {
        let klines = try await api.klines(for: FundPool.all[0])
        XCTAssertNotNil(PriceChart(klines: klines))
    }

    func testFundEndpoints() async throws {
        let quote = try await api.fundQuote(code: "513100")
        XCTAssertNotNil(quote.marketPrice)
        let history = try await api.premiumHistory(code: "513100")
        XCTAssertNotNil(PremiumChart(points: history))
        let fee = try await api.totalFee(code: "513100")
        XCTAssertGreaterThan(fee, 0)
    }

    func testIndexEndpoints() async throws {
        for index in IndexSlug.allCases {
            let rankings = try await api.rankings(index: index)
            XCTAssertFalse(rankings.isEmpty, index.rawValue)
            let trend = try await api.premiumTrend(index: index)
            XCTAssertNotNil(TrendChart(points: trend), index.rawValue)
        }
    }

    func testTrackingErrorInputs() async throws {
        let nav = try await api.navHistory(code: "513100")
        let benchmark = try await api.benchmark(index: .nasdaq100)
        XCTAssertNotNil(FundMath.trackingError(nav: nav, benchmark: benchmark, now: Date()))
    }
}
