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
    public private(set) var priceChart: PriceChart?
    public private(set) var feeText: String
    public private(set) var trackingErrorText: String
    public private(set) var isRefreshing = false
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
    @ObservationIgnored private var snapshot: FundQuote?

    public init(
        meta: EtfMeta,
        api: FundAPI,
        trackingErrors: TrackingErrorProvider,
        seedQuote: Quote? = nil,
        seedFee: String? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.meta = meta
        self.api = api
        self.trackingErrors = trackingErrors
        self.now = now
        realtime = seedQuote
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

    public var lastUpdateText: String {
        lastUpdate.map { FundFormat.clock($0) } ?? FundFormat.clockPlaceholder
    }

    public func dismissNotice(_ id: Notice.ID) {
        if notice?.id == id { notice = nil }
    }

    /// 用列表中更新的行情替换较旧的行情。
    func adopt(seedQuote: Quote?, updatedAt: Date?) {
        guard let seedQuote, let updatedAt, updatedAt > lastUpdate ?? .distantPast else { return }
        realtime = seedQuote
        quote = DetailQuote(realtime: seedQuote, snapshot: snapshot)
        lastUpdate = updatedAt
    }

    /// 首次进入，或数据超过 30 秒时加载。
    public func loadIfNeeded() async {
        if !needsReload, let loadedAt, now().timeIntervalSince(loadedAt) <= FundListStore.freshness { return }
        await refresh()
    }

    /// 已有请求在途时等待它完成，不会并发重复请求。
    public func refresh() async {
        let task = loadTask ?? Task { await load() }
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
    private func load() async {
        // 任务可能在开始执行之前就被取消，此时不能再改动状态。
        guard !Task.isCancelled else { return }
        isRefreshing = true
        needsReload = false
        errorMessage = nil

        async let quote: Void = loadQuote()
        async let price: Void = loadPriceChart()
        async let premium: Void = loadPremiumChart()
        async let fee: Void = loadFee()
        async let trackingError: Void = loadTrackingError()
        _ = await (quote, price, premium, fee, trackingError)

        guard !Task.isCancelled else { return }
        isRefreshing = false
        loadTask = nil
    }

    /// 腾讯实时行情为主，快照补缺。只有从未取得实时行情时才单独展示快照，
    /// 否则上一交易日的收盘数据会盖掉已展示的实时价。
    private func loadQuote() async {
        let api = api
        let meta = meta
        async let snapshotResult = try? api.fundQuote(code: meta.code)

        let latest = try? await api.quotes(for: [meta]).first
        guard !Task.isCancelled else { return }
        if let latest {
            realtime = latest
            showQuote()
        }

        let latestSnapshot = await snapshotResult
        guard !Task.isCancelled else { return }
        if let latestSnapshot { snapshot = latestSnapshot }

        if latest != nil {
            quote = DetailQuote(realtime: realtime, snapshot: snapshot)
        } else if realtime == nil, latestSnapshot != nil {
            showQuote()
        } else if quote == nil {
            errorMessage = "行情加载失败，请稍后重试"
        } else {
            notice = Notice(id: (notice?.id ?? 0) + 1, text: "刷新失败，请稍后重试")
        }
    }

    private func showQuote() {
        quote = DetailQuote(realtime: realtime, snapshot: snapshot)
        lastUpdate = now()
        loadedAt = lastUpdate
    }

    private func loadPriceChart() async {
        let klines = try? await api.klines(for: meta)
        guard !Task.isCancelled else { return }
        if let klines { priceChart = PriceChart(klines: klines) }
        loadedCharts.insert(.price)
    }

    private func loadPremiumChart() async {
        let points = try? await api.premiumHistory(code: meta.code)
        guard !Task.isCancelled else { return }
        if let points { premiumChart = PremiumChart(points: points) }
        loadedCharts.insert(.premium)
    }

    private func loadFee() async {
        let fee = try? await api.totalFee(code: meta.code)
        guard !Task.isCancelled else { return }
        if let fee { feeText = FundFormat.plainPercent(fee) }
    }

    private func loadTrackingError() async {
        let previous = trackingErrorText
        if previous == FundFormat.placeholder { trackingErrorText = Self.calculating }
        let text = try? await trackingErrors.text(for: meta)
        guard !Task.isCancelled else { return }
        trackingErrorText = text ?? previous
    }
}
