import Foundation
import Observation

public enum ChartMode: CaseIterable, Identifiable, Sendable {
    case premium, price

    public var id: Self { self }
    public var tabTitle: String { self == .premium ? "溢折率" : "价格" }
    public var title: String { self == .premium ? "溢折率走势" : "价格走势" }
}

/// 基金详情。可用列表行情先行展示，再补全详情数据。
@MainActor
@Observable
public final class FundDetailStore: Identifiable {
    public let meta: EtfMeta
    public var chartMode: ChartMode = .premium

    public private(set) var quote: DetailQuote?
    public private(set) var premiumChart: PremiumChart?
    public private(set) var premiumChartRefreshFailed = false
    public private(set) var priceChart: PriceChart?
    public private(set) var priceChartRefreshFailed = false
    public private(set) var feeText: String
    public private(set) var trackingErrorText: String
    public private(set) var isRefreshing = false
    public private(set) var isStale = false
    public private(set) var lastUpdate: Date?
    public private(set) var notice: Notice?

    private static let calculating = "计算中"

    private var errorMessage: String?
    private var loadedCharts: Set<ChartMode> = []

    @ObservationIgnored private let api: FundAPI
    @ObservationIgnored private let trackingErrors: TrackingErrorProvider
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// 上次加载被中途取消，重新打开时需要补完。
    @ObservationIgnored private var needsReload = false
    /// 上次完整加载的时间。列表同步来的行情只更新 `lastUpdate`，不影响图表等数据的过期判断。
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var realtime: Quote?
    @ObservationIgnored private var realtimeClock: QuoteClock
    @ObservationIgnored private var snapshotClock = QuoteClock()
    @ObservationIgnored private var adoptionVersion = 0

    public init(
        meta: EtfMeta,
        api: FundAPI,
        trackingErrors: TrackingErrorProvider,
        seedQuote: Quote? = nil,
        seedTimestamp: String? = nil,
        seedFetchedAt: Date? = nil,
        seedFee: String? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.meta = meta
        self.api = api
        self.trackingErrors = trackingErrors
        self.now = now
        realtime = seedQuote
        realtimeClock = QuoteClock(seedQuote?.timestamp ?? seedTimestamp)
        // 种子只代表列表已取得这笔报价，首次加载详情仍需请求图表等数据。
        lastUpdate = seedQuote == nil ? nil : seedFetchedAt
        quote = seedQuote.map { DetailQuote(realtime: $0, snapshot: nil) }
        feeText = seedFee ?? FundFormat.placeholder
        trackingErrorText = meta.index.hasBenchmark
            ? trackingErrors.cachedTexts()[meta.code] ?? FundFormat.placeholder
            : TrackingErrorText.noBenchmark
    }

    public var phase: LoadPhase {
        if quote != nil { return .loaded }
        return errorMessage.map(LoadPhase.failed) ?? .loading
    }

    /// 当前图表的首轮请求是否已结束，用于区分「加载中」与「暂无数据」。
    public var hasLoadedCharts: Bool { loadedCharts.contains(chartMode) }

    public func dismissNotice(_ id: Notice.ID) {
        if notice?.id == id { notice = nil }
    }

    /// 列表缺报时仍可推进比较时间。没有取得报价，不改变获取时间、刷新状态或提示。
    func mergeQuoteTime(_ timestamp: String?) {
        _ = realtimeClock.accept(timestamp)
    }

    /// 与当前展示的腾讯报价比较。防回退时钟可能已由列表推进，不能代替展示值的时间。
    private func isNewer(_ incoming: Quote, fetchedAt: Date) -> Bool {
        if let current = realtime?.timestamp, let next = incoming.timestamp, next != current {
            return next > current
        }
        return fetchedAt > (lastUpdate ?? .distantPast)
    }

    /// 用列表中更新的行情替换较旧的行情。
    func adopt(seedQuote: Quote?, updatedAt: Date?) {
        guard let seedQuote, let updatedAt, seedQuote.code == meta.code,
              isNewer(seedQuote, fetchedAt: updatedAt), realtimeClock.accept(seedQuote.timestamp) else { return }
        adoptionVersion += 1
        realtime = seedQuote
        isStale = false
        notice = nil
        quote = DetailQuote(realtime: seedQuote, snapshot: nil)
        lastUpdate = updatedAt
    }

    /// 首次进入、加载中断或缓存失效时加载。
    public func loadIfNeeded() async {
        let current = now()
        if !needsReload, FundListStore.isFresh(loadedAt, at: current) {
            // 图表可能在报价之后跨午夜返回，回拨后需分别检查截至日期。
            let today = ShanghaiTime.day(current)
            if (priceChart?.asOfDate ?? "") <= today, (premiumChart?.asOfDate ?? "") <= today { return }
        }
        await refresh()
    }

    /// 已有请求在途时等待它完成，不会并发重复请求。
    public func refresh() async {
        let version = adoptionVersion
        let task = loadTask ?? Task { await load(version: version) }
        loadTask = task
        await task.value
    }

    public func cancel() {
        if let loadTask {
            loadTask.cancel()
            needsReload = true
        }
        loadTask = nil
        isRefreshing = false
        notice = nil
        if trackingErrorText == Self.calculating { trackingErrorText = FundFormat.placeholder }
    }

    /// 各接口并发请求、先到先显示；任一失败只影响对应区域，刷新失败时保留已展示的内容。
    private func load(version: Int) async {
        // 任务可能在开始执行之前就被取消，此时不能再改动状态。
        guard !Task.isCancelled else { return }
        isRefreshing = true
        needsReload = false
        errorMessage = nil

        async let quote: Void = loadQuote(version: version)
        async let price: Void = loadPriceChart()
        async let premium: Void = loadPremiumChart()
        async let fee: Void = loadFee()
        async let trackingError: Void = loadTrackingError()
        _ = await (quote, price, premium, fee, trackingError)

        guard !Task.isCancelled else { return }
        isRefreshing = false
        loadTask = nil
    }

    private func loadQuote(version: Int) async {
        guard version == adoptionVersion else { return }
        let latest = try? await api.quotes(for: [meta]).first
        guard !Task.isCancelled else { return }
        let fetchedAt = now()
        let superseded = version != adoptionVersion
        if let latest, !superseded || isNewer(latest, fetchedAt: fetchedAt),
           realtimeClock.accept(latest.timestamp) {
            realtime = latest
            showQuote(DetailQuote(realtime: latest, snapshot: nil), fetchedAt: fetchedAt)
            return
        }
        // 同步后迟到的失败或较旧报价不能把刚采用的列表行情标为刷新失败。
        guard !superseded else { return }

        // 仅在没有腾讯行情时请求快照。等待期间双栏列表可能已经送来新报价。
        if realtime == nil {
            let snapshot = try? await api.fundQuote(code: meta.code)
            guard !Task.isCancelled, version == adoptionVersion else { return }
            if let snapshot, snapshotClock.accept(ShanghaiTime.snapshotDay(snapshot.tradingDate)) {
                showQuote(DetailQuote(realtime: nil, snapshot: snapshot), fetchedAt: now())
                return
            }
        }
        if quote == nil {
            errorMessage = "行情加载失败，请稍后重试"
        } else {
            isStale = true
            notice = Notice(id: (notice?.id ?? 0) + 1, text: "刷新失败，请稍后重试")
        }
    }

    private func showQuote(_ value: DetailQuote, fetchedAt: Date) {
        quote = value
        isStale = false
        notice = nil
        lastUpdate = fetchedAt
        loadedAt = fetchedAt
    }

    private func loadPriceChart() async {
        let klines = try? await api.klines(for: meta)
        guard !Task.isCancelled else { return }
        let current = now()
        // 设备时钟校正后，先移除落在未来的缓存，避免它阻挡正常历史。
        if let cached = priceChart, cached.asOfDate > ShanghaiTime.day(current) { priceChart = nil }
        if let klines, let chart = PriceChart(klines: klines, now: current),
           chart.asOfDate >= (priceChart?.asOfDate ?? "") {
            priceChart = chart
            priceChartRefreshFailed = false
        } else {
            priceChartRefreshFailed = true
        }
        loadedCharts.insert(.price)
    }

    private func loadPremiumChart() async {
        let points = try? await api.premiumHistory(code: meta.code)
        guard !Task.isCancelled else { return }
        let current = now()
        if let cached = premiumChart, cached.asOfDate > ShanghaiTime.day(current) { premiumChart = nil }
        if let points, let chart = PremiumChart(points: points, now: current),
           chart.asOfDate >= (premiumChart?.asOfDate ?? "") {
            premiumChart = chart
            premiumChartRefreshFailed = false
        } else {
            premiumChartRefreshFailed = true
        }
        loadedCharts.insert(.premium)
    }

    private func loadFee() async {
        let fee = try? await api.totalFee(code: meta.code)
        guard !Task.isCancelled else { return }
        feeText = FundFormat.fee(fee)
    }

    private func loadTrackingError() async {
        let previous = trackingErrorText
        if previous == FundFormat.placeholder { trackingErrorText = Self.calculating }
        let text = try? await trackingErrors.text(for: meta)
        guard !Task.isCancelled else { return }
        trackingErrorText = text ?? previous
    }
}
