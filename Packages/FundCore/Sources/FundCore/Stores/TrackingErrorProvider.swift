import Foundation

/// 跟踪误差的唯一来源，列表与详情共用。
///
/// 结果按「上海日期 + 基金代码」缓存到 UserDefaults，当天内不重复计算，跨天失效。
@MainActor
public final class TrackingErrorProvider {
    /// 指数基准取不到，同一指数的其他基金也无法计算。
    struct BenchmarkUnavailable: Error {}

    static let cacheKey = "fund_te_cache_v1"

    private struct Cache: Codable {
        var date: String
        var map: [String: String] = [:]
    }

    private let api: FundAPI
    private let defaults: UserDefaults
    private let now: @Sendable () -> Date
    private var cache: Cache
    private var benchmarks: [IndexSlug: [ClosePoint]] = [:]

    public init(api: FundAPI, defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.defaults = defaults
        self.now = now
        cache = defaults.data(forKey: Self.cacheKey)
            .flatMap { try? JSONDecoder().decode(Cache.self, from: $0) } ?? Cache(date: "")
    }

    /// 当日已算好的结果，键为基金代码。
    public func cachedTexts() -> [String: String] {
        expireIfNeeded()
        return cache.map
    }

    public func text(for fund: EtfMeta) async throws -> String {
        guard fund.index.hasBenchmark else { return TrackingErrorText.noBenchmark }
        if let cached = cachedTexts()[fund.code] { return cached }

        let benchmark = try await benchmark(for: fund.index)
        let nav = try await api.navHistory(code: fund.code)
        try Task.checkCancellation()

        let value = FundMath.trackingError(nav: nav, benchmark: benchmark, now: now())
        let text = FundMath.trackingErrorText(value)
        expireIfNeeded()
        cache.map[fund.code] = text
        defaults.set(try? JSONEncoder().encode(cache), forKey: Self.cacheKey)
        return text
    }

    private func benchmark(for index: IndexSlug) async throws -> [ClosePoint] {
        if let cached = benchmarks[index] { return cached }
        let points: [ClosePoint]
        do {
            points = try await api.benchmark(index: index)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BenchmarkUnavailable()
        }
        benchmarks[index] = points
        return points
    }

    private func expireIfNeeded() {
        let today = ShanghaiTime.day(now())
        guard cache.date != today else { return }
        cache = Cache(date: today)
        benchmarks = [:]
    }
}
