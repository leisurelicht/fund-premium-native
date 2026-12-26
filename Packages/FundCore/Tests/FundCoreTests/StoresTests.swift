import Foundation
import XCTest
@testable import FundCore

@MainActor
final class StoresTests: XCTestCase {
    /// 可调的时钟。
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date
        init(_ value: Date) { self.value = value }
        var date: Date {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private struct Harness {
        let stub: StubTransport
        let clock: Clock
        let trackingErrors: TrackingErrorProvider
        let list: FundListStore
        let api: FundAPI
        let defaults: UserDefaults
    }

    private func makeHarness(at time: String = "2026-01-10 12:00:00", poll: Duration = .seconds(60)) -> Harness {
        let stub = StubTransport()
        let clock = Clock(Fixture.shanghai(time))
        let defaults = UserDefaults(suiteName: "FundCoreTests-\(UUID().uuidString)")!
        let api = FundAPI(transport: stub)
        let now: @Sendable () -> Date = { clock.date }
        let provider = TrackingErrorProvider(api: api, defaults: defaults, now: now)
        let list = FundListStore(api: api, trackingErrors: provider, pollInterval: poll, now: now)
        return Harness(stub: stub, clock: clock, trackingErrors: provider, list: list, api: api, defaults: defaults)
    }

    private func waitUntil(_ what: String, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("等待超时：\(what)", line: line)
    }

    private func stubAuxiliary(_ stub: StubTransport) {
        stub.on("/funds/", json: #"{"data":{"fund":{"fees":[{"rate_pct":0.6},{"rate_pct":0.2}]}}}"#)
        stub.on("/rankings/", json: #"{"data":[{"fund":{"code":"513100"},"rules":[{"action":"create","status":"limited"}]}]}"#)
        stub.on("/premium-trend", json: #"{"data":[{"trading_date":"2026-01-05","median_indicative_premium_pct":1.2}]}"#)

        let days = Fixture.days(from: "2025-12-01", count: 31)
        let nav = days.enumerated().map { #"{"valuation_date":"\#($1)","nav":\#($0.isMultiple(of: 2) ? 1.0 : 1.001)}"# }
        let points = days.map { #"{"trading_date":"\#($0)","close":100}"# }
        stub.on("/nav-history", json: #"{"data":[\#(nav.joined(separator: ","))]}"#)
        stub.on("/benchmark", json: #"{"data":{"points":[\#(points.joined(separator: ","))]}}"#)
    }

    // MARK: 列表

    func testListLoadsQuotesAndAuxiliaryData() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        stubAuxiliary(h.stub)
        XCTAssertEqual(h.list.phase, .loading)
        XCTAssertFalse(h.list.isTrading, "2026-01-10 是周六")

        await h.list.refresh()
        XCTAssertEqual(h.list.phase, .loaded)
        XCTAssertEqual(h.list.currentCards.count, 12)
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 1)

        await waitUntil("费率与跟踪误差") {
            h.list.cards.values.joined().allSatisfy { $0.feeText == "0.80%" && $0.trackingErrorText != "--" }
        }
        let card = h.list.currentCards.first { $0.id == "513100" }
        XCTAssertEqual(card?.subscription, .limited)
        XCTAssertEqual(h.list.cards[.us50]?.map(\.trackingErrorText), ["无基准", "无基准"])
        XCTAssertEqual(h.stub.count("us-50/benchmark"), 0)
        await waitUntil("趋势") { h.list.trends.count == 4 }

        // 再次刷新不重复请求已成功的辅助数据
        let before = h.stub.requests.count
        await h.list.refresh(manual: true)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.stub.requests.count, before + 1)
    }

    func testInitialFailureThenRetry() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", error: .notConnectedToInternet)
        await h.list.refresh()
        XCTAssertEqual(h.list.phase, .failed("网络请求失败，请检查网络后重试"))

        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await h.list.refresh(manual: true)
        XCTAssertEqual(h.list.phase, .loaded)
        XCTAssertFalse(h.list.isRefreshing)
    }

    func testAuxiliaryFailuresDoNotBlockAndRetryOnlyManually() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        h.stub.on("qdiilens.com", json: "{}", status: 500)
        await h.list.refresh()
        XCTAssertEqual(h.list.phase, .loaded)
        await waitUntil("全部辅助请求失败") { h.stub.count("/funds/") >= 19 && h.stub.count("/benchmark") >= 3 }
        XCTAssertEqual(h.list.currentCards.first?.feeText, "--")
        XCTAssertEqual(h.list.currentCards.first?.trackingErrorText, "--")
        XCTAssertNil(h.list.currentTrend)
        try? await Task.sleep(for: .milliseconds(50))

        let before = h.stub.requests.count
        await h.list.refresh()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.stub.requests.count, before + 1, "自动刷新不重试失败的辅助请求")

        stubAuxiliary(h.stub)
        await h.list.refresh(manual: true)
        await waitUntil("手动刷新后补全") { h.list.currentCards.allSatisfy { $0.feeText == "0.80%" } }
    }

    func testRefreshFailureKeepsOldData() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await h.list.refresh()
        let cards = h.list.currentCards

        h.stub.on("qt.gtimg.cn", error: .timedOut)
        await h.list.refresh()
        XCTAssertEqual(h.list.phase, .loaded)
        XCTAssertEqual(h.list.currentCards.map(\.priceText), cards.map(\.priceText))
        XCTAssertTrue(h.list.isStale)
        XCTAssertNil(h.list.notice, "自动刷新失败不弹提示")

        await h.list.refresh(manual: true)
        XCTAssertEqual(h.list.notice?.text, "行情刷新失败")

        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(price: "2.500"))
        await h.list.refresh()
        XCTAssertFalse(h.list.isStale)
        XCTAssertEqual(h.list.currentCards.first?.priceText, "2.500")
    }

    func testConcurrentRefreshesShareOneRequest() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn") { _ in
            try await Task.sleep(for: .milliseconds(60))
            return HTTPResponse(status: 200, body: Fixture.allQuotes())
        }
        async let a: Void = h.list.refresh()
        async let b: Void = h.list.refresh(manual: true)
        async let c: Void = h.list.refresh(manual: true)
        _ = await (a, b, c)
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 1)
        XCTAssertFalse(h.list.isRefreshing)
    }

    func testPartialQuotesShowPlaceholders() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(excluding: ["513100"]))
        await h.list.refresh()
        XCTAssertEqual(h.list.currentCards.count, 12)
        XCTAssertEqual(h.list.currentCards.last?.id, "513100", "缺失溢折率排最后")
        XCTAssertEqual(h.list.currentCards.last?.priceText, "--")
    }

    // MARK: 轮询

    func testPollingOnlyDuringTradingHours() async {
        let h = makeHarness(at: "2026-01-05 10:00:00", poll: .milliseconds(20))
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        h.list.startPolling(force: true)
        await waitUntil("交易时段持续轮询") { h.stub.count("qt.gtimg.cn") >= 3 }

        h.clock.date = Fixture.shanghai("2026-01-05 12:00:00")
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(h.list.isTrading)
        let idle = h.stub.count("qt.gtimg.cn")
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), idle, "午休不轮询")

        h.clock.date = Fixture.shanghai("2026-01-05 13:00:00")
        await waitUntil("下午恢复") { h.stub.count("qt.gtimg.cn") > idle }
        h.list.stop()
        try? await Task.sleep(for: .milliseconds(40))
        let stopped = h.stub.requests.count
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(h.stub.requests.count, stopped, "停止后不再有任何请求")
    }

    func testStopThenRestartRefreshesImmediately() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn") { _ in
            try await Task.sleep(for: .seconds(30))
            throw URLError(.timedOut)
        }
        h.list.startPolling(force: true)
        await waitUntil("首个请求发出") { h.stub.count("qt.gtimg.cn") == 1 }
        h.list.stop()

        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        h.list.startPolling(force: true)
        await waitUntil("重新打开后立即刷新") { h.list.phase == .loaded }
        h.list.stop()
    }

    func testChartCompletionAfterMidnightAndClockRollbackOnReentry() async {
        let h = makeHarness(at: "2026-01-10 23:59:58")
        stubDetail(h.stub)
        let detail = makeDetail(h)
        let (priceGate, priceRelease) = AsyncStream<Void>.makeStream()
        let (premiumGate, premiumRelease) = AsyncStream<Void>.makeStream()
        h.stub.on("fqkline") { _ in
            for await _ in priceGate { break }
            let body = #"{"code":0,"data":{"sh513100":{"day":[["2026-01-10",2,2,3,1,1],["2026-01-11",2,2,3,1,1]]}}}"#
            return HTTPResponse(status: 200, body: Data(body.utf8))
        }
        h.stub.on("premium-history") { _ in
            for await _ in premiumGate { break }
            let body = #"{"data":[{"trading_date":"2026-01-10","indicative_premium_pct":1},{"trading_date":"2026-01-11","indicative_premium_pct":2}]}"#
            return HTTPResponse(status: 200, body: Data(body.utf8))
        }
        let quoteTime = h.clock.date
        let pending = Task { await detail.loadIfNeeded() }
        await waitUntil("报价先到，两张图仍在途") {
            detail.lastUpdate == quoteTime && h.stub.count("fqkline") == 1 && h.stub.count("premium-history") == 1
        }
        h.clock.date += 3
        priceRelease.finish()
        premiumRelease.finish()
        await pending.value
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-11")
        XCTAssertEqual(detail.premiumChart?.asOfDate, "2026-01-11")
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 1)

        // 回拨至 23:59:59，报价年龄仍为正。图表恢复不能冒充行情刷新成功。
        h.clock.date -= 2
        h.stub.on("qt.gtimg.cn", error: .timedOut)
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("fqkline"), 2)
        XCTAssertEqual(h.stub.count("premium-history"), 2)
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-10")
        XCTAssertEqual(detail.premiumChart?.asOfDate, "2026-01-10")
        XCTAssertFalse(detail.priceChartRefreshFailed)
        XCTAssertFalse(detail.premiumChartRefreshFailed)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertEqual(detail.lastUpdate, quoteTime)
        XCTAssertTrue(detail.isStale)
        XCTAssertNotNil(detail.notice)
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("fqkline"), 2)
        XCTAssertTrue(detail.isStale)
    }

    func testClockRollbackOnDetailReentryReloadsBothCharts() async {
        let h = makeHarness(at: "2026-01-11 12:00:00")
        stubDetail(h.stub)
        let detail = makeDetail(h)
        h.stub.on("fqkline", json: #"{"code":0,"data":{"sh513100":{"day":[["2026-01-10",2,2,3,1,1],["2026-01-11",2,2,3,1,1]]}}}"#)
        h.stub.on("premium-history", json: #"{"data":[{"trading_date":"2026-01-10","indicative_premium_pct":1},{"trading_date":"2026-01-11","indicative_premium_pct":2}]}"#)
        await detail.loadIfNeeded()
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-11")
        XCTAssertEqual(detail.premiumChart?.asOfDate, "2026-01-11")

        // 与详情重新出现时的 .task 一样，走缓存判断，不强制刷新。
        h.clock.date = Fixture.shanghai("2026-01-10 12:00:00")
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("fqkline"), 2)
        XCTAssertEqual(h.stub.count("premium-history"), 2)
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-10")
        XCTAssertEqual(detail.premiumChart?.asOfDate, "2026-01-10")
        XCTAssertFalse(detail.priceChartRefreshFailed)
        XCTAssertFalse(detail.premiumChartRefreshFailed)
        XCTAssertEqual(detail.lastUpdate, h.clock.date)

        await detail.loadIfNeeded()
        h.clock.date += 30
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 2)
        h.clock.date += 0.1
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 3)
    }

    func testClockRollbackOnListReturnRefetchesOutsideTradingHours() async {
        let h = makeHarness()
        defer { h.list.stop() }
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await h.list.refresh()
        h.clock.date -= 1
        h.list.startPolling(force: false)
        await waitUntil("时钟回拨后返回列表立即更新") { h.list.lastUpdate == h.clock.date }
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 2)
    }

    func testReturningWithinThirtySecondsDoesNotRefetch() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await h.list.refresh()
        h.clock.date += 20
        h.list.startPolling(force: false)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 1)
        h.list.pausePolling()

        h.clock.date += 20
        h.list.startPolling(force: false)
        await waitUntil("超过 30 秒重新拉取") { h.stub.count("qt.gtimg.cn") == 2 }
        h.list.stop()
    }

    func testAuxiliaryReloadsOnNewShanghaiDay() async {
        let h = makeHarness(at: "2026-01-10 23:59:00")
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        stubAuxiliary(h.stub)
        await h.list.refresh()
        await waitUntil("首日加载完成") { h.stub.count("/nav-history") == 17 && h.list.trends.count == 4 }
        await waitUntil("首日费率") { h.list.cards.values.joined().allSatisfy { $0.feeText != "--" } }
        try? await Task.sleep(for: .milliseconds(30))

        h.clock.date += 120
        await h.list.refresh()
        await waitUntil("次日重新加载") { h.stub.count("/nav-history") == 34 && h.stub.count("/premium-trend") == 8 }
    }

    func testCancelledBeforeStartLeavesNothingRunning() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        // 弹窗打开后立即关闭：轮询任务还没开始执行
        h.list.startPolling(force: true)
        h.list.stop()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(h.stub.requests.isEmpty)

        // 刷新任务刚创建就停止：无论它是否已开始执行，停止之后都不应再发请求
        let pending = Task { await h.list.refresh(manual: true) }
        while !h.list.isRefreshing { await Task.yield() }
        h.list.stop()
        let count = h.stub.requests.count
        await pending.value
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(h.list.isRefreshing)
        XCTAssertEqual(h.stub.requests.count, count, "停止后不应再启动任何请求")

        let detail = makeDetail(h)
        let loading = Task { await detail.refresh() }
        await Task.yield()
        detail.cancel()
        await loading.value
        XCTAssertFalse(detail.isRefreshing, "取消后刷新按钮必须可用")
    }

    func testBenchmarkFailureIsRequestedOncePerIndex() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        stubAuxiliary(h.stub)
        h.stub.on("/benchmark", json: "", status: 500)
        await h.list.refresh()
        await waitUntil("三个指数的基准都已请求") { h.stub.count("/benchmark") >= 3 }
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(h.stub.count("/benchmark"), 3, "基准失败后不应按基金逐只重复请求")
        XCTAssertEqual(h.stub.count("/nav-history"), 0)
    }

    func testManualRefreshDuringAuxiliaryLoadRetriesEarlierFailures() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        stubAuxiliary(h.stub)
        h.stub.on("nasdaq-100/premium-trend", json: "", status: 500)
        h.stub.on("sp-500/premium-trend") { _ in
            try await Task.sleep(for: .milliseconds(120))
            throw URLError(.timedOut)
        }
        await h.list.refresh()
        await waitUntil("首个趋势已失败") { h.stub.count("nasdaq-100/premium-trend") == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        h.stub.on("nasdaq-100/premium-trend", json: #"{"data":[{"trading_date":"2026-01-05","median_indicative_premium_pct":2}]}"#)
        await h.list.refresh(manual: true)
        await waitUntil("在途批次结束后补做重试") { h.list.trends[.nasdaq100] != nil }
    }

    func testStopClearsNotice() async {
        let h = makeHarness()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await h.list.refresh()
        h.stub.on("qt.gtimg.cn", error: .timedOut)
        await h.list.refresh(manual: true)
        XCTAssertNotNil(h.list.notice)
        h.list.stop()
        XCTAssertNil(h.list.notice, "重新打开时不应再弹出旧提示")
    }

    // MARK: 跟踪误差缓存

    func testTrackingErrorCachePersistsForTheDayOnly() async throws {
        let h = makeHarness(at: "2026-01-10 10:00:00")
        stubAuxiliary(h.stub)
        let fund = FundPool.find("513100")!
        let text = try await h.trackingErrors.text(for: fund)
        XCTAssertTrue(text.hasSuffix("%"))
        _ = try await h.trackingErrors.text(for: fund)
        XCTAssertEqual(h.stub.count("/nav-history"), 1)

        let clock = h.clock
        let relaunched = TrackingErrorProvider(api: h.api, defaults: h.defaults, now: { clock.date })
        let cached = try await relaunched.text(for: fund)
        XCTAssertEqual(cached, text)
        XCTAssertEqual(h.stub.count("/nav-history"), 1, "重启后当天仍命中缓存")

        clock.date = Fixture.shanghai("2026-01-11 00:00:01")
        XCTAssertTrue(relaunched.cachedTexts().isEmpty)
        _ = try await relaunched.text(for: fund)
        XCTAssertEqual(h.stub.count("/nav-history"), 2, "跨天失效")
    }

    // MARK: 详情

    private func makeDetail(_ h: Harness, code: String = "513100", seed: Quote? = nil) -> FundDetailStore {
        let clock = h.clock
        return FundDetailStore(
            meta: FundPool.find(code)!, api: h.api, trackingErrors: h.trackingErrors,
            seedQuote: seed, now: { clock.date }
        )
    }

    private func stubDetail(_ stub: StubTransport) {
        stubAuxiliary(stub)
        stub.on("qt.gtimg.cn", data: Fixture.gb18030(Fixture.quoteLine()))
        stub.on("fqkline", json: #"{"code":0,"data":{"sh513100":{"qfqday":[["2026-01-05","1","2","3","0.5","9"]]}}}"#)
        stub.on("/premium-history", json: #"{"data":[{"trading_date":"2026-01-05","indicative_premium_pct":1.5}]}"#)
        stub.on("513100/quote", json: #"{"data":{"market_price":2.2}}"#)
    }

    func testSeedDoesNotSkipInitialLoadOrClearFailureOnReopen() async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        defer { model.list.stop() }
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await model.list.refresh()
        model.open("513100")
        let detail = model.detail(for: "513100")!
        XCTAssertEqual(detail.lastUpdate, model.list.lastUpdate)
        h.stub.on("qt.gtimg.cn", error: .timedOut)
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), 2)
        XCTAssertEqual(h.stub.count("fqkline"), 1)
        XCTAssertTrue(detail.isStale)
        let failure = detail.notice
        XCTAssertNotNil(failure)
        model.path = []
        model.open("513100")
        XCTAssertTrue(detail.isStale)
        XCTAssertEqual(detail.notice, failure)
        XCTAssertEqual(detail.lastUpdate, model.list.lastUpdate)

        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(price: "2.300"))
        await model.list.refresh()
        model.syncFeaturedDetail()
        XCTAssertEqual(detail.quote?.priceText, "2.300")
        XCTAssertFalse(detail.isStale)
        XCTAssertNil(detail.notice)
    }

    func testSameSeedDuringDetailRequestPreservesRealFailure() async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        defer { model.list.stop() }
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await model.list.refresh()
        model.open("513100")
        let detail = model.detail(for: "513100")!
        let (gate, release) = AsyncStream<Void>.makeStream()
        h.stub.on("qt.gtimg.cn") { _ in
            for await _ in gate { break }
            throw URLError(.timedOut)
        }
        let pending = Task { await detail.loadIfNeeded() }
        await waitUntil("种子行情展示后仍请求详情") { h.stub.count("qt.gtimg.cn") == 2 }
        model.syncFeaturedDetail()
        XCTAssertTrue(detail.isRefreshing)
        release.finish()
        await pending.value
        XCTAssertFalse(detail.isRefreshing)
        XCTAssertTrue(detail.isStale)
        XCTAssertNotNil(detail.notice)
        XCTAssertEqual(detail.lastUpdate, model.list.lastUpdate)
    }

    func testRetainedSeedKeepsOriginalFetchTime() async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        defer { model.list.stop() }
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await model.list.refresh()
        let original = model.list.lastUpdate
        let older = Fixture.quoteLine(price: "1.900").replacingOccurrences(of: "20260105", with: "20260104")
        h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(older + Fixture.quoteLine(code: "159501")))
        await model.list.refresh()
        XCTAssertFalse(original == model.list.lastUpdate)
        let retained = model.detail(for: "513100")!
        XCTAssertEqual(retained.quote?.priceText, "2.142")
        XCTAssertEqual(retained.lastUpdate, original)
        XCTAssertEqual(model.detail(for: "159501")?.lastUpdate, model.list.lastUpdate)
        XCTAssertNil(model.detail(for: "513500")?.lastUpdate)
    }

    func testReopenPrefersNewerMarketTimeOverLateHiddenDetail() async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        defer { model.list.stop() }
        model.open("513100")
        let detail = model.detail(for: "513100")!
        let (gate, release) = AsyncStream<Void>.makeStream()
        h.stub.on("qt.gtimg.cn") { _ in
            for await _ in gate { break }
            let old = Fixture.quoteLine(price: "1.900").replacingOccurrences(of: "150003", with: "100100")
            return HTTPResponse(status: 200, body: Fixture.gb18030(old))
        }
        let pending = Task { await detail.refresh() }
        await waitUntil("详情请求在途") { h.stub.count("qt.gtimg.cn") == 1 }
        model.path = []
        let new = Fixture.quoteLine(price: "2.300").replacingOccurrences(of: "150003", with: "100200")
        h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(new))
        await model.list.refresh()
        release.finish()
        await pending.value
        XCTAssertEqual(detail.quote?.priceText, "1.900")
        guard let detailFetch = detail.lastUpdate, let listFetch = model.list.lastUpdate else {
            XCTFail("列表与详情都应记录获取时间")
            return
        }
        XCTAssertGreaterThan(detailFetch, listFetch)
        let requests = h.stub.count("qt.gtimg.cn")
        model.open("513100")
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.count("qt.gtimg.cn"), requests)
        XCTAssertEqual(detail.quote?.priceText, "2.300")
        XCTAssertEqual(detail.lastUpdate, model.list.lastUpdate)
        XCTAssertFalse(detail.isStale)
        XCTAssertFalse(detail.isRefreshing)
        XCTAssertNil(detail.notice)
    }

    func testAdoptionUsesFetchTimeForTiesAndUndatedQuotes() async {
        for time in ["20260105100100", ""] {
            let h = makeHarness()
            let detail = makeDetail(h)
            func row(_ price: String) -> Quote {
                QuoteParser.parse(Fixture.quoteLine(price: price)
                    .replacingOccurrences(of: "20260105150003", with: time))[0]
            }
            detail.adopt(seedQuote: row("2.100"), updatedAt: h.clock.date)
            detail.adopt(seedQuote: row("1.900"), updatedAt: h.clock.date - 1)
            XCTAssertEqual(detail.quote?.priceText, "2.100")
            XCTAssertEqual(detail.lastUpdate, h.clock.date)
            detail.adopt(seedQuote: row("2.300"), updatedAt: h.clock.date + 1)
            XCTAssertEqual(detail.quote?.priceText, "2.300")
            XCTAssertEqual(detail.lastUpdate, h.clock.date + 1)
        }
    }

    func testNewerMarketTimeFromOverlappingDetailRequest() async {
        let h = makeHarness()
        let detail = makeDetail(h)
        let (gate, release) = AsyncStream<Void>.makeStream()
        h.stub.on("qt.gtimg.cn") { _ in
            for await _ in gate { break }
            let new = Fixture.quoteLine(price: "2.400").replacingOccurrences(of: "150003", with: "100300")
            return HTTPResponse(status: 200, body: Fixture.gb18030(new))
        }
        let pending = Task { await detail.refresh() }
        await waitUntil("等待列表同步") { h.stub.count("qt.gtimg.cn") == 1 }
        let row = Fixture.quoteLine(price: "2.300").replacingOccurrences(of: "150003", with: "100200")
        detail.adopt(seedQuote: QuoteParser.parse(row).first, updatedAt: h.clock.date - 1)
        XCTAssertTrue(detail.isRefreshing)
        release.finish()
        await pending.value
        XCTAssertEqual(detail.quote?.priceText, "2.400")
        XCTAssertEqual(detail.lastUpdate, h.clock.date)
        XCTAssertFalse(detail.isRefreshing)
        XCTAssertFalse(detail.isStale)
        XCTAssertNil(detail.notice)
    }

    func testCachedDetailClockOnReopen() async {
        await checkCachedClock(afterFailure: true) { model in
            model.open("513100")
        }
    }

    func testCachedDetailClockOnSplitSync() async {
        await checkCachedClock(afterFailure: false) { model in
            model.path = ["513100"]
            model.syncFeaturedDetail()
        }
    }

    func testCachedDetailClockOnNavigationRestore() async {
        await checkCachedClock(afterFailure: false) { model in
            _ = model.detail(for: "513100")
        }
    }

    private func checkCachedClock(afterFailure: Bool, reenter: (FundAppModel) -> Void) async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        defer { model.list.stop() }
        func respond(_ time: String, price: String) {
            let row = Fixture.quoteLine(price: price).replacingOccurrences(of: "20260105150003", with: time)
            h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(row))
        }

        model.open("513100")
        let detail = model.detail(for: "513100")!
        respond("20260105150003", price: "2.142")
        await detail.refresh()
        if afterFailure {
            h.stub.on("qt.gtimg.cn", error: .timedOut)
            await detail.refresh()
        }
        let updated = detail.lastUpdate
        let notice = detail.notice
        XCTAssertNotNil(updated)
        XCTAssertEqual(detail.isStale, afterFailure)
        model.path = []
        respond("20260106150003", price: "2.300")
        await model.list.refresh()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(excluding: ["513100"]))
        await model.list.refresh()
        XCTAssertNil(model.list.freshQuote(for: "513100"))

        reenter(model)
        XCTAssertEqual(detail.lastUpdate, updated)
        XCTAssertEqual(detail.isStale, afterFailure)
        XCTAssertEqual(detail.notice, notice)
        XCTAssertEqual(detail.quote?.priceText, "2.142")

        respond("20260105153000", price: "1.900")
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertEqual(detail.lastUpdate, updated)
        XCTAssertTrue(detail.isStale)
        XCTAssertNotNil(detail.notice)

        respond("20260106150003", price: "2.300")
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.300")
        XCTAssertFalse(detail.isStale)
        XCTAssertNil(detail.notice)
    }

    func testNewDetailInheritsQuoteClockAfterMissingRow() async {
        let h = makeHarness()
        let model = FundAppModel(api: h.api, defaults: h.defaults)
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        await model.list.refresh()
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(excluding: ["513100"]))
        await model.list.refresh()
        XCTAssertNil(model.list.seed(for: "513100").quote)

        let detail = model.detail(for: "513100")!
        for time in ["20260104150003", ""] {
            let row = Fixture.quoteLine(price: "1.900").replacingOccurrences(of: "20260105150003", with: time)
            h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(row))
            await detail.refresh()
            XCTAssertNil(detail.quote)
            XCTAssertNil(detail.lastUpdate)
        }
        h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(Fixture.quoteLine()))
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        model.list.stop()
    }

    func testDuplicateRowsSyncNewestQuoteInEitherOrder() async {
        let old = Fixture.quoteLine(price: "1.900").replacingOccurrences(of: "20260105", with: "20260104")
        let new = Fixture.quoteLine(price: "2.300").replacingOccurrences(of: "20260105", with: "20260106")
        for batch in [old + new, new + old] {
            let h = makeHarness()
            let model = FundAppModel(api: h.api, defaults: h.defaults)
            h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
            await model.list.refresh()
            model.open("513100")
            let detail = model.detail(for: "513100")!
            h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(batch))
            await model.list.refresh()
            XCTAssertFalse(model.list.isStale)
            XCTAssertEqual(model.list.freshQuote(for: "513100")?.price, 2.3)
            model.syncFeaturedDetail()
            XCTAssertEqual(detail.quote?.priceText, "2.300")
            await detail.refresh()
            XCTAssertFalse(detail.isStale)
            XCTAssertEqual(detail.quote?.priceText, "2.300")
            model.list.stop()
        }
    }

    func testQuoteClockSurvivesMissingAndUndatedRows() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        await h.list.refresh()
        await detail.refresh()
        for (price, time) in [("1.700", ""), ("1.900", "20260104150003")] {
            let row = Fixture.quoteLine(price: price).replacingOccurrences(of: "20260105150003", with: time)
            h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(row))
            await h.list.refresh()
            await detail.refresh()
            XCTAssertEqual(h.list.seed(for: "513100").quote?.price, 2.142)
            XCTAssertEqual(detail.quote?.priceText, "2.142")
            XCTAssertTrue(detail.isStale)
        }
        h.stub.on("qt.gtimg.cn", data: Fixture.allQuotes(excluding: ["513100"]))
        await h.list.refresh()
        XCTAssertNil(h.list.seed(for: "513100").quote)
        for time in ["bad", "20260104150003", "20260106150003"] {
            let row = Fixture.quoteLine(price: "2.300").replacingOccurrences(of: "20260105150003", with: time)
            h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(row))
            await h.list.refresh()
            XCTAssertEqual(h.list.freshQuote(for: "513100")?.price, time == "20260106150003" ? 2.3 : nil)
        }
    }

    func testAdoptionSupersedesInFlightDetailResponse() async {
        for status in [503, 200] {
            let h = makeHarness()
            let detail = makeDetail(h)
            let (gate, release) = AsyncStream<Void>.makeStream()
            h.stub.on("qt.gtimg.cn") { _ in
                for await _ in gate { break }
                return HTTPResponse(status: status, body: Fixture.gb18030(Fixture.quoteLine()))
            }
            let pending = Task { await detail.refresh() }
            await waitUntil("详情行情已发出") { h.stub.count("qt.gtimg.cn") == 1 }
            let row = Fixture.quoteLine(price: "2.300").replacingOccurrences(of: "20260105", with: "20260106")
            detail.adopt(seedQuote: QuoteParser.parse(row).first, updatedAt: h.clock.date)
            release.finish()
            await pending.value
            XCTAssertEqual(detail.quote?.priceText, "2.300")
            XCTAssertFalse(detail.isStale)
            XCTAssertNil(detail.notice)
            XCTAssertFalse(detail.isRefreshing)
        }
    }

    func testSnapshotRejectsWrongCodeAndRegressingDay() async {
        let h = makeHarness()
        let detail = makeDetail(h)
        func stub(_ code: String, _ day: String, _ price: Double) {
            h.stub.on("513100/quote", json: """
            {"data":{"code":"\(code)","trading_date":"\(day)","market_price":\(price),"prev_close":-1,"nav":0,"iopv":-2}}
            """)
        }
        stub("513500", "2026-01-05", 1.7)
        await detail.refresh()
        XCTAssertNil(detail.quote)
        stub("513100", "2026-01-05", 2.1)
        await detail.refresh()
        let updated = detail.lastUpdate
        XCTAssertEqual(detail.quote?.prevCloseText, "--")
        XCTAssertEqual(detail.quote?.referenceText, "--")
        for day in ["", "2026-01-04"] {
            h.clock.date += 60
            stub("513100", day, 1.9)
            await detail.refresh()
            XCTAssertEqual(detail.quote?.priceText, "2.100")
            XCTAssertEqual(detail.lastUpdate, updated)
            XCTAssertTrue(detail.isStale)
        }
        stub("513100", "2026-01-06", 2.3)
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.300")
        XCTAssertFalse(detail.isStale)
    }

    func testDelayedQuotesCannotRollBackListOrDetail() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        await h.list.refresh()
        await detail.refresh()
        XCTAssertEqual(h.stub.count("513100/quote"), 0)
        let older = Fixture.quoteLine(price: "1.900").replacingOccurrences(of: "20260105", with: "20260104")
        h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(older))
        h.clock.date += 60
        await h.list.refresh()
        await detail.refresh()
        XCTAssertTrue(h.list.isStale)
        XCTAssertTrue(detail.isStale)
        XCTAssertEqual(h.list.seed(for: "513100").quote?.price, 2.142)
        XCTAssertNil(h.list.freshQuote(for: "513100"))
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        detail.adopt(seedQuote: QuoteParser.parse(older).first, updatedAt: h.clock.date)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        stubDetail(h.stub)
        await detail.refresh()
        XCTAssertFalse(detail.isStale)
        XCTAssertNil(detail.notice)
    }

    func testMissingPricesAndWrongSymbolDoNotCountAsSuccess() async {
        let h = makeHarness()
        let detail = makeDetail(h)
        h.stub.on("qt.gtimg.cn", data: Fixture.gb18030(
            Fixture.quoteLine(code: "513500") + Fixture.quoteLine(price: "0")
        ))
        h.stub.on("513100/quote", json: #"{"data":{"market_price":null,"nav":2}}"#)
        await detail.refresh()
        XCTAssertNil(detail.quote)
        XCTAssertNil(detail.lastUpdate)
        h.stub.on("513100/quote", json: #"{"data":{"market_price":2.2,"nav":2,"trading_date":"2026-01-04"}}"#)
        await detail.refresh()
        XCTAssertEqual(detail.quote?.sourceText, "QDII Lens 快照 · 2026-01-04")
        XCTAssertEqual(detail.quote?.premiumText, "+10.00%")
        XCTAssertEqual(detail.quote?.referenceLabel, "净值 NAV")
    }

    func testDetailLoadsEverything() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        XCTAssertEqual(detail.phase, .loading)
        await detail.refresh()
        XCTAssertEqual(detail.phase, .loaded)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertEqual(detail.priceChart?.latestText, "2.000")
        XCTAssertEqual(detail.premiumChart?.latestText, "+1.50%")
        XCTAssertEqual(detail.feeText, "0.80%")
        XCTAssertTrue(detail.trackingErrorText.hasSuffix("%"))
        XCTAssertFalse(detail.isRefreshing)

        let before = h.stub.requests.count
        await detail.loadIfNeeded()
        XCTAssertEqual(h.stub.requests.count, before, "30 秒内不重复加载")
    }

    func testDetailSurvivesPartialFailure() async {
        let h = makeHarness()
        stubDetail(h.stub)
        h.stub.on("qdiilens.com", json: "", status: 500)
        let detail = makeDetail(h)
        await detail.refresh()
        XCTAssertEqual(detail.phase, .loaded)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertNotNil(detail.priceChart)
        XCTAssertNil(detail.premiumChart)
        XCTAssertTrue(detail.hasLoadedCharts)
        XCTAssertEqual(detail.feeText, "--")
        XCTAssertEqual(detail.trackingErrorText, "--")
    }

    func testDetailTotalFailure() async {
        let h = makeHarness()
        let empty = makeDetail(h)
        await empty.refresh()
        XCTAssertEqual(empty.phase, .failed("行情加载失败，请稍后重试"))

        let seeded = makeDetail(h, seed: QuoteParser.parse(Fixture.quoteLine())[0])
        XCTAssertEqual(seeded.phase, .loaded, "列表行情先行展示")
        await seeded.refresh()
        XCTAssertEqual(seeded.phase, .loaded)
        XCTAssertEqual(seeded.quote?.priceText, "2.142")
        XCTAssertEqual(seeded.notice?.text, "刷新失败，请稍后重试")
    }

    func testDetailRefreshFailureKeepsCharts() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        await detail.refresh()
        h.stub.on("http", error: .notConnectedToInternet)
        await detail.refresh()
        XCTAssertNotNil(detail.priceChart)
        XCTAssertNotNil(detail.premiumChart)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertNotNil(detail.notice)
    }

    /// 腾讯行情失败时，不能用上一交易日的快照覆盖已展示的实时价。
    func testDetailKeepsRealtimeQuoteWhenOnlySnapshotSucceeds() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        await detail.refresh()
        let updated = detail.lastUpdate
        XCTAssertEqual(detail.quote?.priceText, "2.142")

        h.clock.date += 60
        h.stub.on("qt.gtimg.cn", error: .timedOut)
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertEqual(detail.quote?.openText, "2.130")
        XCTAssertEqual(detail.lastUpdate, updated, "行情没有更新，时间也不应变化")
        XCTAssertNotNil(detail.notice)
    }

    func testIncompleteFeesStayUnavailableUntilManualRetry() async {
        let h = makeHarness()
        defer { h.list.stop() }
        stubDetail(h.stub)
        h.stub.on("/funds/513100", json: #"{"data":{"fund":{"fees":[{"rate_pct":0.6},{}]}}}"#)
        let detail = makeDetail(h)
        await h.list.refresh()
        await waitUntil("列表已请求其他费率") { h.list.seed(for: "159501").fee != nil }
        await detail.refresh()
        XCTAssertEqual(detail.feeText, "--")
        XCTAssertEqual(h.list.currentCards.first { $0.id == "513100" }?.feeText, "--")
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        h.stub.on("/funds/513100", json: #"{"data":{"fund":{"fees":[{"rate_pct":0}]}}}"#)
        await h.list.refresh(manual: true)
        await waitUntil("重新取得显式零费率") { h.list.seed(for: "513100").fee == "0.00%" }
        await detail.refresh()
        XCTAssertEqual(detail.feeText, "0.00%")
        h.stub.on("/funds/513100", json: #"{"data":{"fund":{"fees":[]}}}"#)
        h.clock.date += 86400
        await h.list.refresh()
        await waitUntil("跨日无有效明细时移除原费率") { h.list.seed(for: "513100").fee == nil }
        await detail.refresh()
        XCTAssertEqual(detail.feeText, "--")
    }

    func testPremiumChartFailureIsLocalAndRecoveryClearsWarning() async {
        let h = makeHarness(at: "2026-01-10 12:00:00")
        stubDetail(h.stub)
        let detail = makeDetail(h)
        let overflow = #"{"data":[{"trading_date":"2026-01-04","indicative_premium_pct":-1e308},{"trading_date":"2026-01-05","indicative_premium_pct":1e308}]}"#
        h.stub.on("premium-history", json: overflow)
        await detail.refresh()
        XCTAssertNil(detail.premiumChart)
        XCTAssertTrue(detail.premiumChartRefreshFailed)
        XCTAssertNotNil(detail.priceChart)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertFalse(detail.isStale)

        stubDetail(h.stub)
        await detail.refresh()
        let original = detail.premiumChart
        XCTAssertEqual(original?.asOfDate, "2026-01-05")
        XCTAssertFalse(detail.premiumChartRefreshFailed)
        h.stub.on("premium-history", error: .timedOut)
        await detail.refresh()
        XCTAssertTrue(detail.premiumChartRefreshFailed)
        XCTAssertEqual(detail.premiumChart, original)
        for response in [overflow, #"{"data":[]}"#,
                         #"{"data":[{"trading_date":"2026-01-04","indicative_premium_pct":1}]}"#,
                         #"{"data":[{"trading_date":"2026-01-11","indicative_premium_pct":1}]}"#] {
            h.stub.on("premium-history", json: response)
            await detail.refresh()
            XCTAssertTrue(detail.premiumChartRefreshFailed)
            XCTAssertEqual(detail.premiumChart, original)
            XCTAssertFalse(detail.isStale)
            XCTAssertFalse(detail.priceChartRefreshFailed)
        }
        h.stub.on("premium-history", json: #"{"data":[{"trading_date":"2026-01-10","indicative_premium_pct":2},{"trading_date":"2099-01-01","indicative_premium_pct":99}]}"#)
        await detail.refresh()
        XCTAssertEqual(detail.premiumChart?.asOfDate, "2026-01-10")
        XCTAssertEqual(detail.premiumChart?.latestText, "+2.00%")
        XCTAssertFalse(detail.premiumChartRefreshFailed)
    }

    func testFutureKlineCannotBlockRecoveryAcrossShanghaiMidnight() async {
        let h = makeHarness(at: "2026-01-10 23:59:59")
        stubDetail(h.stub)
        let detail = makeDetail(h)
        let future = #"["2099-01-01",2,2,3,1,1]"#
        let today = #"["2026-01-10",2,2,3,1,1]"#
        let tomorrow = #"["2026-01-11",2,2,3,1,1]"#
        func respond(_ rows: [String]) {
            h.stub.on("fqkline", json: #"{"code":0,"data":{"sh513100":{"day":[\#(rows.joined(separator: ","))]}}}"#)
        }
        respond([future])
        await detail.refresh()
        XCTAssertNil(detail.priceChart)
        XCTAssertTrue(detail.priceChartRefreshFailed)
        respond([tomorrow, future, today])
        await detail.refresh()
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-10")
        XCTAssertFalse(detail.priceChartRefreshFailed)
        h.clock.date += 1
        await detail.refresh()
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-11")
        h.clock.date -= 1
        respond([today])
        await detail.refresh()
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-10")
        XCTAssertFalse(detail.priceChartRefreshFailed)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
    }

    func testBrokenKlineIsLocalAndRetainedChartHasCutoff() async {
        let h = makeHarness()
        stubDetail(h.stub)
        let detail = makeDetail(h)
        let broken = #"{"code":0,"data":{"sh513100":{"day":[["2026-01-06",2,2,1,3,1],["2026-01-07","2bad",2,3,1,1]]}}}"#
        h.stub.on("fqkline", json: broken)
        await detail.refresh()
        XCTAssertNil(detail.priceChart)
        XCTAssertTrue(detail.priceChartRefreshFailed)
        XCTAssertEqual(detail.quote?.priceText, "2.142")
        XCTAssertNotNil(detail.premiumChart)
        stubDetail(h.stub)
        await detail.refresh()
        XCTAssertFalse(detail.priceChartRefreshFailed)
        let original = detail.priceChart
        XCTAssertEqual(original?.asOfDate, "2026-01-05")
        for response in [broken, #"{"code":0,"data":{"sh513100":{"day":[["2026-01-04",2,2,3,1,1]]}}}"#] {
            h.stub.on("fqkline", json: response)
            await detail.refresh()
            XCTAssertEqual(detail.priceChart, original)
            XCTAssertTrue(detail.priceChartRefreshFailed)
            XCTAssertFalse(detail.isStale)
        }
        h.stub.on("fqkline", json: "", status: 501)
        await detail.refresh()
        XCTAssertEqual(detail.priceChart, original)
        XCTAssertTrue(detail.priceChartRefreshFailed)
        h.stub.on("fqkline", json: #"{"code":0,"data":{"sh513100":{"day":[["2026-01-06",2,2,3,1,1]]}}}"#)
        await detail.refresh()
        XCTAssertEqual(detail.priceChart?.asOfDate, "2026-01-06")
        XCTAssertFalse(detail.priceChartRefreshFailed)
    }

    func testSlowKlineDoesNotBlockOtherSections() async {
        let h = makeHarness()
        stubDetail(h.stub)
        h.stub.on("fqkline") { _ in
            try await Task.sleep(for: .seconds(30))
            throw URLError(.timedOut)
        }
        let detail = makeDetail(h)
        let loading = Task { await detail.refresh() }
        await waitUntil("其余区域先显示") {
            detail.quote != nil && detail.premiumChart != nil && detail.feeText == "0.80%"
        }
        XCTAssertTrue(detail.hasLoadedCharts)
        detail.chartMode = .price
        XCTAssertFalse(detail.hasLoadedCharts, "价格图仍在加载，不应显示暂无数据")
        detail.cancel()
        await loading.value
    }

    func testDetailFallsBackToSnapshotWithoutRealtime() async {
        let h = makeHarness()
        stubDetail(h.stub)
        h.stub.on("qt.gtimg.cn", error: .timedOut)
        let detail = makeDetail(h)
        await detail.refresh()
        XCTAssertEqual(detail.quote?.priceText, "2.200")
        XCTAssertNotNil(detail.lastUpdate)
    }

    func testDetailReloadsAfterBeingCancelledMidway() async {
        let h = makeHarness()
        stubDetail(h.stub)
        h.stub.on("/nav-history") { _ in
            try await Task.sleep(for: .seconds(30))
            throw URLError(.timedOut)
        }
        let detail = makeDetail(h)
        let loading = Task { await detail.refresh() }
        await waitUntil("行情已更新、正在算跟踪误差") { detail.trackingErrorText == "计算中" }
        detail.cancel()
        await loading.value
        XCTAssertEqual(detail.trackingErrorText, "--")

        stubAuxiliary(h.stub)
        stubDetail(h.stub)
        await detail.loadIfNeeded()
        XCTAssertTrue(detail.trackingErrorText.hasSuffix("%"), "30 秒内重新打开也要补完被取消的加载")
    }

    // MARK: 根模型

    /// 双栏布局中列表与详情同时可见，两边的价格必须一致。
    func testFeaturedDetailFollowsListQuotes() async {
        let stub = StubTransport()
        stub.on("qt.gtimg.cn", data: Fixture.allQuotes(price: "1.900"))
        let defaults = UserDefaults(suiteName: "FundCoreTests-\(UUID().uuidString)")!
        let model = FundAppModel(api: FundAPI(transport: stub), defaults: defaults)
        await model.list.refresh()
        model.open("513100")
        let detail = model.detail(for: "513100")
        XCTAssertEqual(detail?.quote?.priceText, "1.900")

        stub.on("qt.gtimg.cn", data: Fixture.allQuotes(price: "2.142"))
        await model.list.refresh()
        model.syncFeaturedDetail()
        XCTAssertEqual(detail?.quote?.priceText, "2.142")
        XCTAssertEqual(detail?.lastUpdate, model.list.lastUpdate)

        // 只同步了行情，图表等数据仍需加载
        stubDetail(stub)
        await detail?.loadIfNeeded()
        XCTAssertNotNil(detail?.priceChart)
        model.list.stop()
    }

    func testCancelDoesNotLeaveTrackingErrorCalculating() async {
        let h = makeHarness()
        stubDetail(h.stub)
        h.stub.on("/nav-history") { _ in
            try await Task.sleep(for: .seconds(30))
            throw URLError(.timedOut)
        }
        let detail = makeDetail(h)
        let loading = Task { await detail.refresh() }
        await waitUntil("开始计算") { detail.trackingErrorText == "计算中" }
        detail.cancel()
        await loading.value
        XCTAssertEqual(detail.trackingErrorText, "--")
        h.stub.on("/nav-history", error: .timedOut)
        await detail.refresh()
        XCTAssertEqual(detail.trackingErrorText, "--")
    }

    func testAppModelVisibilityAndNavigation() async {
        let stub = StubTransport()
        stub.on("qt.gtimg.cn", data: Fixture.allQuotes())
        let defaults = UserDefaults(suiteName: "FundCoreTests-\(UUID().uuidString)")!
        let model = FundAppModel(api: FundAPI(transport: stub), defaults: defaults)
        XCTAssertNil(model.featuredCode)

        model.setActive(true)
        await waitUntil("激活后立即刷新") { model.list.phase == .loaded }
        XCTAssertEqual(model.featuredCode, model.list.currentCards.first?.id)

        model.open("513300")
        XCTAssertEqual(model.featuredCode, "513300")
        XCTAssertEqual(model.detail(for: "513300")?.quote?.priceText, "2.142")
        XCTAssertTrue(model.detail(for: "513300") === model.detail(for: "513300"))
        XCTAssertNil(model.detail(for: "000000"))

        model.selectIndex(.dowJones)
        XCTAssertEqual(model.featuredCode, "513400")

        let count = stub.count("qt.gtimg.cn")
        model.setActive(false)
        model.setActive(true)
        await waitUntil("重新激活立即刷新") { stub.count("qt.gtimg.cn") > count }
        model.setActive(false)
    }
}
