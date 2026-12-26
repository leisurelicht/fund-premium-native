import Foundation
import Observation

/// 「涨了吗」列表：行情轮询 + 申购状态 / 费率 / 跟踪误差 / 趋势等辅助数据。
///
/// 行情决定页面状态；辅助数据各自加载，失败只影响对应位置。
@MainActor
@Observable
public final class FundListStore {
    /// 列表和详情只复用 0 至 30 秒内的缓存。设备时间回拨后需重新拉取。
    static func isFresh(_ fetchedAt: Date?, at now: Date) -> Bool {
        guard let fetchedAt else { return false }
        return (0...30).contains(now.timeIntervalSince(fetchedAt))
    }

    public var selectedIndex: IndexSlug = .nasdaq100 {
        didSet {
            guard selectedIndex != oldValue else { return }
            trendLedger.retryFailures()
            loadTrends()
        }
    }

    public private(set) var cards: [IndexSlug: [FundCard]] = [:]
    public private(set) var trends: [IndexSlug: TrendChart] = [:]
    public private(set) var isTrading: Bool
    public private(set) var lastUpdate: Date?
    /// 用户手动触发的刷新正在进行。
    public private(set) var isRefreshing = false
    /// 最近一次刷新失败，当前展示的是旧数据。
    public private(set) var isStale = false
    public private(set) var notice: Notice?

    private var errorMessage: String?

    @ObservationIgnored private let api: FundAPI
    @ObservationIgnored private let trackingErrors: TrackingErrorProvider
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let pollInterval: Duration

    @ObservationIgnored private var quoteClocks: [String: QuoteClock] = [:]
    @ObservationIgnored private var retainedCodes: Set<String> = []
    // 保留旧价时一并保留其实际获取时间，不能套用新批次的时间。
    private struct FetchedQuote {
        let quote: Quote
        let fetchedAt: Date
    }

    @ObservationIgnored private var quotes: [String: FetchedQuote] = [:]
    @ObservationIgnored private var orders: [IndexSlug: PremiumOrder] = [:]
    @ObservationIgnored private var subscriptions: [String: SubscriptionStatus] = [:]
    @ObservationIgnored private var fees: [String: String] = [:]
    @ObservationIgnored private var trackingErrorTexts: [String: String] = [:]

    @ObservationIgnored private var auxiliaryDay: String
    @ObservationIgnored private var trendLedger = LoadLedger<IndexSlug>()
    @ObservationIgnored private var subscriptionLedger = LoadLedger<IndexSlug>()
    @ObservationIgnored private var feeLedger = LoadLedger<String>()
    @ObservationIgnored private var trackingErrorLedger = LoadLedger<String>()

    // 被取消的任务不会再写回状态，因此取消后可以直接置空并启动新任务。
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var trendTask: Task<Void, Never>?
    @ObservationIgnored private var auxiliaryTask: Task<Void, Never>?

    public init(
        api: FundAPI,
        trackingErrors: TrackingErrorProvider,
        pollInterval: Duration = .seconds(5),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.trackingErrors = trackingErrors
        self.pollInterval = pollInterval
        self.now = now
        isTrading = ShanghaiTime.isTradingHours(now())
        auxiliaryDay = ShanghaiTime.day(now())
        trackingErrorTexts = trackingErrors.cachedTexts()
    }

    // MARK: 展示

    public var currentCards: [FundCard] { cards[selectedIndex] ?? [] }
    public var currentTrend: TrendChart? { trends[selectedIndex] }

    public var phase: LoadPhase {
        if let errorMessage { return .failed(errorMessage) }
        if lastUpdate == nil { return .loading }
        return currentCards.isEmpty ? .empty : .loaded
    }

    public var lastUpdateText: String {
        lastUpdate.map { FundFormat.clock($0, timeZone: ShanghaiTime.timeZone) } ?? FundFormat.clockPlaceholder
    }

    public func dismissNotice(_ id: Notice.ID) {
        if notice?.id == id { notice = nil }
    }

    /// 缺报时仍将最近有效行情时间传给首次打开的详情。
    func seed(for code: String) -> (quote: Quote?, fee: String?, timestamp: String?, fetchedAt: Date?) {
        let entry = quotes[code]
        return (entry?.quote, fees[code], quoteClocks[code]?.latest, entry?.fetchedAt)
    }

    /// 回退时保留的旧价仍可展示，但不能当成本轮新报价同步给详情。
    func freshQuote(for code: String) -> Quote? {
        retainedCodes.contains(code) ? nil : quotes[code]?.quote
    }

    // MARK: 轮询

    /// 开始轮询。强制刷新或缓存失效时立即请求。
    func startPolling(force: Bool) {
        pollTask?.cancel()
        let interval = pollInterval
        let current = now()
        let refreshNow = force || !Self.isFresh(lastUpdate, at: current)
        isTrading = ShanghaiTime.isTradingHours(current)
        pollTask = Task { [weak self] in
            // 弹窗打开后立即关闭时，任务会在开始执行前就被取消。
            guard !Task.isCancelled else { return }
            if refreshNow { await self?.refresh() }
            while true {
                do { try await Task.sleep(for: interval) } catch { return }
                await self?.pollTick()
            }
        }
    }

    func pausePolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// 停止轮询并取消所有进行中的请求。
    func stop() {
        pausePolling()
        for task in [fetchTask, trendTask, auxiliaryTask] { task?.cancel() }
        fetchTask = nil
        trendTask = nil
        auxiliaryTask = nil
        isRefreshing = false
        notice = nil
    }

    private func pollTick() async {
        guard !Task.isCancelled else { return }
        isTrading = ShanghaiTime.isTradingHours(now())
        if isTrading { await refresh() }
    }

    // MARK: 刷新

    /// 拉取行情。已有请求在途时等待它完成，不会并发重复请求。
    public func refresh(manual: Bool = false) async {
        if manual {
            isRefreshing = true
            errorMessage = nil
            trendLedger.retryFailures()
            subscriptionLedger.retryFailures()
            feeLedger.retryFailures()
            trackingErrorLedger.retryFailures()
        }
        let task = fetchTask ?? Task { await fetchQuotes() }
        fetchTask = task
        await task.value
    }

    private func fetchQuotes() async {
        // 任务可能在开始执行之前就被 stop() 取消，此时不能再启动任何请求。
        guard !Task.isCancelled else { return }
        resetAuxiliaryIfNewDay()
        loadTrends()

        let result: Result<[Quote], Error>
        do {
            result = .success(try await api.quotes(for: FundPool.all))
        } catch {
            result = .failure(error)
        }
        guard !Task.isCancelled else { return }
        fetchTask = nil

        switch result {
        case .success(let items):
            let fetchedAt = now()
            var incoming: [String: FetchedQuote] = [:]
            retainedCodes.removeAll()
            for item in items {
                if quoteClocks[item.code, default: QuoteClock()].accept(item.timestamp) {
                    incoming[item.code] = FetchedQuote(quote: item, fetchedAt: fetchedAt)
                } else {
                    incoming[item.code] = quotes[item.code]
                    retainedCodes.insert(item.code)
                }
            }
            quotes = incoming
            lastUpdate = fetchedAt
            isTrading = ShanghaiTime.isTradingHours(fetchedAt)
            isStale = !retainedCodes.isEmpty
            notice = nil
            errorMessage = nil
            rebuildCards()
            loadAuxiliary()
        case .failure(let error):
            if lastUpdate == nil {
                errorMessage = FundAPIError.message(for: error)
            } else {
                isStale = true
                if isRefreshing { post("行情刷新失败") }
            }
        }
        isRefreshing = false
    }

    private func rebuildCards() {
        guard lastUpdate != nil else { return }
        for index in IndexSlug.allCases {
            let list = FundPool.funds(in: index).map { fund in
                FundCard(
                    meta: fund,
                    quote: quotes[fund.code]?.quote,
                    subscription: subscriptions[fund.code],
                    trackingError: trackingErrorTexts[fund.code],
                    fee: fees[fund.code]
                )
            }
            let ordered = orders[index, default: PremiumOrder()].apply(to: list)
            if cards[index] != ordered { cards[index] = ordered }
        }
    }

    private func post(_ text: String) {
        notice = Notice(id: (notice?.id ?? 0) + 1, text: text)
    }

    // MARK: 辅助数据

    /// 常驻进程会跨天运行，每个上海日期重新拉取一次趋势、申购状态、费率与跟踪误差。
    private func resetAuxiliaryIfNewDay() {
        let today = ShanghaiTime.day(now())
        guard today != auxiliaryDay else { return }
        auxiliaryDay = today
        trendTask?.cancel()
        trendTask = nil
        auxiliaryTask?.cancel()
        auxiliaryTask = nil
        trendLedger = LoadLedger()
        subscriptionLedger = LoadLedger()
        feeLedger = LoadLedger()
        trackingErrorLedger = LoadLedger()
        trackingErrorTexts = trackingErrors.cachedTexts()
    }

    private func loadTrends() {
        guard trendTask == nil, !trendLedger.pending(in: IndexSlug.allCases).isEmpty else { return }
        trendTask = Task {
            await withTaskGroup(of: Void.self) { group in
                for index in trendLedger.pending(in: IndexSlug.allCases) {
                    group.addTask { await self.loadTrend(index) }
                }
            }
            guard !Task.isCancelled else { return }
            trendTask = nil
            // 加载期间若有手动刷新，把此前失败的部分补做一遍。
            loadTrends()
        }
    }

    private func loadTrend(_ index: IndexSlug) async {
        let points = try? await api.premiumTrend(index: index)
        guard !Task.isCancelled else { return }
        if let points {
            trendLedger.succeed(index)
            trends[index] = TrendChart(points: points)
        } else {
            trendLedger.fail(index)
        }
    }

    private func loadAuxiliary() {
        guard auxiliaryTask == nil, hasPendingAuxiliary else { return }
        auxiliaryTask = Task {
            async let subscriptions: Void = loadSubscriptions()
            async let fees: Void = loadFees()
            async let errors: Void = loadTrackingErrors()
            _ = await (subscriptions, fees, errors)
            guard !Task.isCancelled else { return }
            auxiliaryTask = nil
            loadAuxiliary()
        }
    }

    private var hasPendingAuxiliary: Bool {
        !subscriptionLedger.pending(in: IndexSlug.allCases).isEmpty
            || !feeLedger.pending(in: FundPool.all.map(\.code)).isEmpty
            || !trackingErrorLedger.pending(in: FundPool.tracked.map(\.code)).isEmpty
    }

    private func loadSubscriptions() async {
        for index in subscriptionLedger.pending(in: IndexSlug.allCases) {
            let items = try? await api.rankings(index: index)
            guard !Task.isCancelled else { return }
            guard let items else {
                subscriptionLedger.fail(index)
                continue
            }
            subscriptionLedger.succeed(index)
            for fund in FundPool.funds(in: index) { subscriptions[fund.code] = nil }
            for item in items {
                if let status = FundMath.subscriptionStatus(from: item.rules) {
                    subscriptions[item.code] = status
                }
            }
            rebuildCards()
        }
    }

    /// 逐只请求，避免对非官方接口瞬时并发。
    private func loadFees() async {
        for code in feeLedger.pending(in: FundPool.all.map(\.code)) {
            let total = try? await api.totalFee(code: code)
            guard !Task.isCancelled else { return }
            guard let total else {
                feeLedger.fail(code)
                if fees.removeValue(forKey: code) != nil { rebuildCards() }
                continue
            }
            feeLedger.succeed(code)
            fees[code] = FundFormat.fee(total)
            rebuildCards()
        }
    }

    /// 三个指数并行，指数内逐只请求。基准失败时整组跳过，不按基金重复请求。
    private func loadTrackingErrors() async {
        await withTaskGroup(of: Void.self) { group in
            for index in IndexSlug.allCases where index.hasBenchmark {
                group.addTask { await self.loadTrackingErrors(in: index) }
            }
        }
    }

    private func loadTrackingErrors(in index: IndexSlug) async {
        let codes = trackingErrorLedger.pending(in: FundPool.funds(in: index).map(\.code))
        for (offset, code) in codes.enumerated() {
            guard let fund = FundPool.find(code) else { continue }
            let result: Result<String, Error>
            do {
                result = .success(try await trackingErrors.text(for: fund))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let text):
                trackingErrorLedger.succeed(code)
                if trackingErrorTexts[code] != text {
                    trackingErrorTexts[code] = text
                    rebuildCards()
                }
            case .failure(is TrackingErrorProvider.BenchmarkUnavailable):
                codes[offset...].forEach { trackingErrorLedger.fail($0) }
                return
            case .failure:
                trackingErrorLedger.fail(code)
            }
        }
    }
}
