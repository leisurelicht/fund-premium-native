import Foundation
import XCTest
@testable import FundCore

final class RulesTests: XCTestCase {
    func testFundPool() {
        XCTAssertEqual(FundPool.funds(in: .nasdaq100).map(\.code), [
            "513100", "159501", "513300", "159941", "159659", "159660",
            "159696", "513110", "159513", "159632", "513390", "513870",
        ])
        XCTAssertEqual(FundPool.funds(in: .sp500).map(\.code), ["513500", "159612", "159655", "513650"])
        XCTAssertEqual(FundPool.funds(in: .us50).map(\.code), ["513850", "159577"])
        XCTAssertEqual(FundPool.funds(in: .dowJones).map(\.code), ["513400"])
        for fund in FundPool.all {
            XCTAssertEqual(fund.market, fund.code.hasPrefix("5") ? .sh : .sz, fund.code)
        }
        XCTAssertEqual(FundPool.find("159696")?.symbol, "sz159696")
        XCTAssertEqual(FundPool.find("513850")?.fullName, "易方达MSCI美国50ETF")
        XCTAssertNil(FundPool.find("000000"))
    }

    func testPremium() throws {
        XCTAssertEqual(try XCTUnwrap(FundMath.premium(price: 2.1, nav: 2)), 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(FundMath.premium(price: 1.9, nav: 2)), -5, accuracy: 1e-9)
        XCTAssertNil(FundMath.premium(price: nil, nav: 2))
        XCTAssertNil(FundMath.premium(price: 2, nav: nil))
        XCTAssertNil(FundMath.premium(price: 2, nav: 0))
    }

    func testPercentAndPrice() {
        XCTAssertEqual(FundFormat.percent(1.234), "+1.23%")
        XCTAssertEqual(FundFormat.percent(-0.5), "-0.50%")
        XCTAssertEqual(FundFormat.percent(0), "+0.00%")
        XCTAssertEqual(FundFormat.percent(nil), "--")
        XCTAssertEqual(FundFormat.price(2.1), "2.100")
        XCTAssertEqual(FundFormat.price(nil), "--")
        XCTAssertEqual(FundFormat.plainPercent(.nan), "--")
    }

    /// 期望值来自 JavaScript 的 `toFixed`。
    func testFixedMatchesJavaScript() {
        XCTAssertEqual(FundFormat.fixed(2.5, 0), "3")
        XCTAssertEqual(FundFormat.fixed(0.125, 2), "0.13")
        XCTAssertEqual(FundFormat.fixed(-0.125, 2), "-0.13")
        XCTAssertEqual(FundFormat.fixed(1.005, 2), "1.00")
        XCTAssertEqual(FundFormat.fixed(-0.001, 2), "-0.00")
        XCTAssertEqual(FundFormat.fixed(-0.0, 2), "0.00")
    }

    func testAmount() {
        XCTAssertEqual(FundFormat.amount(wan: 35210), "3.52亿")
        XCTAssertEqual(FundFormat.amount(wan: 10000), "1.00亿")
        XCTAssertEqual(FundFormat.amount(wan: 9999.4), "9999万")
        XCTAssertEqual(FundFormat.amount(wan: 1), "1万")
        XCTAssertEqual(FundFormat.amount(wan: 0.5), "--")
        XCTAssertEqual(FundFormat.amount(wan: 0), "0")
        XCTAssertEqual(FundFormat.amount(wan: nil), "--")
    }

    func testDates() {
        XCTAssertEqual(FundFormat.shortDate("2026-01-05"), "01/05")
        XCTAssertEqual(FundFormat.shortDate(""), "--")
        XCTAssertEqual(FundFormat.shortDate("2026"), "2026")
        let date = Fixture.shanghai("2026-01-05 09:05:07")
        XCTAssertEqual(FundFormat.clock(date, timeZone: ShanghaiTime.timeZone), "09:05:07")
    }

    func testTones() {
        XCTAssertEqual([0.01, -0.01, 0, nil].map { ChangeTone($0) }, [.up, .down, .flat, .flat])
        let premiums: [Double?] = [0.51, 0.5, 0.01, 0, -0.5, -0.51, nil]
        XCTAssertEqual(premiums.map { PremiumTone($0) }, [.high, .mild, .mild, .flat, .flat, .discount, .flat])
    }

    func testSubscriptionStatus() {
        func status(_ rules: [(String?, String?)]) -> SubscriptionStatus? {
            FundMath.subscriptionStatus(from: rules.map { SubscriptionRule(action: $0.0, status: $0.1) })
        }
        XCTAssertEqual(status([("redeem", "open"), ("create", "suspended")])?.label, "暂停申购")
        XCTAssertEqual(status([("etf_create", "limited")])?.label, "限大额")
        XCTAssertEqual(status([("create", "open"), ("create", "limited")])?.label, "开放")
        XCTAssertNil(status([("create", "unknown")]))
        XCTAssertNil(status([("create", nil), ("create", "open")]), "只看第一条 create 规则")
        XCTAssertNil(status([(nil, "open")]))
        XCTAssertNil(status([]))
    }

    func testTradingHoursBoundaries() {
        // 2026-01-05 是周一
        let cases: [(String, Bool)] = [
            ("2026-01-05 09:29:59", false), ("2026-01-05 09:30:00", true),
            ("2026-01-05 11:30:59", true), ("2026-01-05 11:31:00", false),
            ("2026-01-05 12:59:59", false), ("2026-01-05 13:00:00", true),
            ("2026-01-05 15:00:00", true), ("2026-01-05 15:01:00", false),
            ("2026-01-09 10:00:00", true), ("2026-01-10 10:00:00", false), ("2026-01-11 10:00:00", false),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(ShanghaiTime.isTradingHours(Fixture.shanghai(text)), expected, text)
        }
    }

    func testShanghaiDayDoesNotDependOnDeviceTimeZone() {
        let date = ISO8601DateFormatter().date(from: "2026-01-04T17:00:00Z")!
        XCTAssertEqual(ShanghaiTime.day(date), "2026-01-05")
        XCTAssertEqual(ShanghaiTime.oneYearBefore(date), "2025-01-05")
    }

    // MARK: 跟踪误差

    private let now = Fixture.shanghai("2026-06-30 12:00:00")

    /// 交替产生 ±d 的收益差：均值为 0，便于手算样本方差。
    private func series(diffs: [Double], start: String = "2026-01-01") -> (nav: [NavPoint], index: [ClosePoint]) {
        let days = Fixture.days(from: start, count: diffs.count + 1)
        var nav = [NavPoint(date: days[0], nav: 1)]
        for (offset, diff) in diffs.enumerated() {
            nav.append(NavPoint(date: days[offset + 1], nav: nav[offset].nav * (1 + diff)))
        }
        return (nav, days.map { ClosePoint(date: $0, close: 100) })
    }

    private func alternating(_ count: Int) -> [Double] {
        (0..<count).map { $0.isMultiple(of: 2) ? 0.001 : -0.001 }
    }

    func testTrackingErrorUsesSampleVariance() throws {
        let data = series(diffs: alternating(20))
        let value = try XCTUnwrap(
            FundMath.trackingError(nav: data.nav.reversed(), benchmark: data.index, now: now)
        )
        // Σ(d²) = 20 × 1e-6，除以 n-1 = 19
        XCTAssertEqual(value, (20 * 1e-6 / 19).squareRoot() * 242.0.squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(FundMath.trackingErrorText(value), "1.60%")
    }

    func testTrackingErrorInsufficientSamples() {
        let data = series(diffs: alternating(19))
        XCTAssertEqual(data.nav.count, 20)
        XCTAssertNil(FundMath.trackingError(nav: data.nav, benchmark: data.index, now: now))
        XCTAssertEqual(FundMath.trackingErrorText(nil), "数据不足")
        XCTAssertEqual(FundMath.trackingErrorText(.nan), "数据不足")
        XCTAssertEqual(FundMath.trackingErrorText(.infinity), "数据不足")
    }

    func testTrackingErrorSkipsUnchangedNav() {
        // 20 个有效差值夹杂一天净值未更新：跳过后仍为 20 个样本，结果不变。
        var diffs = alternating(20)
        diffs.insert(0, at: 10)
        let withGap = series(diffs: diffs)
        let plain = series(diffs: alternating(20))
        XCTAssertEqual(
            FundMath.trackingError(nav: withGap.nav, benchmark: withGap.index, now: now)!,
            FundMath.trackingError(nav: plain.nav, benchmark: plain.index, now: now)!,
            accuracy: 1e-12
        )
    }

    func testTrackingErrorSkipsMissingBenchmarkDates() {
        // 缺一个基准日会同时失去前后两个收益差：21 → 19，不足 20 个样本。
        var data = series(diffs: alternating(21))
        XCTAssertNotNil(FundMath.trackingError(nav: data.nav, benchmark: data.index, now: now))
        data.index.remove(at: 10)
        XCTAssertNil(FundMath.trackingError(nav: data.nav, benchmark: data.index, now: now))
    }

    func testTrackingErrorIgnoresDataOlderThanOneYear() {
        // 起点正好是一年前当天（含）：21 个净值点、20 个收益差全部有效。
        let included = series(diffs: alternating(20), start: "2025-06-30")
        XCTAssertNotNil(FundMath.trackingError(nav: included.nav, benchmark: included.index, now: now))
        // 起点早一天：最早一个点被剔除，只剩 19 个收益差。
        let excluded = series(diffs: alternating(20), start: "2025-06-29")
        XCTAssertNil(FundMath.trackingError(nav: excluded.nav, benchmark: excluded.index, now: now))
    }

    // MARK: 排序

    func testOrderSortsOnceThenKeepsAndAppends() {
        var order = PremiumOrder()
        let first = order.apply(to: [
            Fixture.card("A", premium: 3), Fixture.card("B", premium: nil),
            Fixture.card("C", premium: -1), Fixture.card("D", premium: 3),
        ])
        XCTAssertEqual(first.map(\.id), ["C", "A", "D", "B"], "升序，缺失排最后，同值保持原顺序")

        let second = order.apply(to: [
            Fixture.card("X", premium: -9), Fixture.card("A", premium: -5),
            Fixture.card("B", premium: -8), Fixture.card("C", premium: 9), Fixture.card("D", premium: 0),
        ])
        XCTAssertEqual(second.map(\.id), ["C", "A", "D", "B", "X"], "保持已定顺序，新基金追加到末尾")

        let third = order.apply(to: [Fixture.card("Y", premium: 0), Fixture.card("X", premium: 1), Fixture.card("A", premium: 1)])
        XCTAssertEqual(third.map(\.id), ["A", "X", "Y"])
    }

    // MARK: 详情行情合并

    func testDetailQuotePrefersRealtime() {
        let realtime = QuoteParser.parse(Fixture.quoteLine())[0]
        let stale = FundQuote(
            marketPrice: 2.2, iopv: 2, priceChangePct: 9, indicativePremiumPct: 0.3,
            prevClose: 2.11, turnoverCny: 500_000_000
        )
        let merged = DetailQuote(realtime: realtime, snapshot: stale)
        XCTAssertEqual(merged, DetailQuote(realtime: realtime, snapshot: nil), "快照不能覆盖实时行情")

        // 详情与列表卡片对同一份行情必须显示相同的数字
        let card = FundCard(meta: FundPool.find("513100")!, quote: realtime)
        XCTAssertEqual(merged.priceText, card.priceText)
        XCTAssertEqual(merged.changeText, card.changeText)
        XCTAssertEqual(merged.premiumText, card.premiumText)
        XCTAssertEqual(merged.referenceText, card.referenceText)
        XCTAssertEqual(merged.amountText, card.amountText)

        var partial = realtime
        partial.iopv = nil
        partial.amountWan = nil
        let filled = DetailQuote(realtime: partial, snapshot: stale)
        XCTAssertEqual(filled.referenceText, "2.040")
        XCTAssertEqual(filled.amountText, "--")
        XCTAssertEqual(filled.premiumText, "+5.00%")
        partial.nav = nil
        XCTAssertEqual(DetailQuote(realtime: partial, snapshot: stale).premiumText, "--")

        let snapshotOnly = DetailQuote(realtime: nil, snapshot: FundQuote(marketPrice: 2, iopv: 2))
        XCTAssertEqual(snapshotOnly.premiumText, "+0.00%")
        XCTAssertEqual(snapshotOnly.openText, "--")
        XCTAssertEqual(snapshotOnly.turnoverText, "--")
    }

    func testFundCardPlaceholdersAndUS50() {
        let us50 = FundCard(meta: FundPool.find("513850")!, quote: nil, trackingError: "1.00%")
        XCTAssertEqual(us50.trackingErrorText, "无基准")
        XCTAssertEqual(us50.priceText, "--")
        XCTAssertEqual(us50.premiumText, "--")
        XCTAssertEqual(us50.feeText, "--")
        XCTAssertNil(us50.subscription)
    }
}
