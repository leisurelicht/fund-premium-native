import Foundation
import Observation

/// 一个 App 实例的根模型：列表、详情与导航状态，并按可见性启停轮询。
@MainActor
@Observable
public final class FundAppModel {
    public let list: FundListStore

    /// 用户打开的详情（基金代码）。为空表示停留在列表。
    public var path: [String] = []

    /// App 在前台（iOS）或弹窗已打开（macOS）。
    public private(set) var isActive = false

    @ObservationIgnored private var isListVisible = true
    @ObservationIgnored private let api: FundAPI
    @ObservationIgnored private let trackingErrors: TrackingErrorProvider
    @ObservationIgnored private var details: [String: FundDetailStore] = [:]

    public init(api: FundAPI = FundAPI(), defaults: UserDefaults = .standard) {
        self.api = api
        trackingErrors = TrackingErrorProvider(api: api, defaults: defaults)
        list = FundListStore(api: api, trackingErrors: trackingErrors)
    }

    /// 多栏布局右侧应展示的基金：用户选择优先，否则取当前指数排在首位的基金。
    public var featuredCode: String? {
        path.last ?? list.currentCards.first?.id
    }

    public func open(_ code: String) {
        if path.last != code { syncDetail(code) }
        path = [code]
    }

    /// 多栏布局中列表与详情同时可见，列表轮询到新行情后同步给右侧详情，避免两边价格不一致。
    public func syncFeaturedDetail() {
        if let featuredCode { syncDetail(featuredCode) }
    }

    private func syncDetail(_ code: String) {
        cachedDetail(for: code)?.adopt(seedQuote: list.freshQuote(for: code), updatedAt: list.lastUpdate)
    }

    private func cachedDetail(for code: String) -> FundDetailStore? {
        guard let store = details[code] else { return nil }
        store.mergeQuoteTime(list.seed(for: code).timestamp)
        return store
    }

    public func selectIndex(_ index: IndexSlug) {
        guard index != list.selectedIndex else { return }
        path = []
        list.selectedIndex = index
    }

    public func detail(for code: String) -> FundDetailStore? {
        if let store = cachedDetail(for: code) { return store }
        guard let meta = FundPool.find(code) else { return nil }
        let seed = list.seed(for: code)
        let store = FundDetailStore(
            meta: meta,
            api: api,
            trackingErrors: trackingErrors,
            seedQuote: seed.quote,
            seedTimestamp: seed.timestamp,
            seedFetchedAt: seed.fetchedAt,
            seedFee: seed.fee
        )
        details[code] = store
        return store
    }

    /// 回到前台 / 打开弹窗时立即刷新一次；离开时停止轮询并取消请求。
    public func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            if isListVisible { list.startPolling(force: true) }
        } else {
            list.stop()
            details.values.forEach { $0.cancel() }
        }
    }

    /// 列表被详情页完全遮挡时暂停轮询，重新可见时恢复。
    public func setListVisible(_ visible: Bool) {
        guard visible != isListVisible else { return }
        isListVisible = visible
        guard isActive else { return }
        if visible {
            list.startPolling(force: false)
        } else {
            list.pausePolling()
        }
    }
}
