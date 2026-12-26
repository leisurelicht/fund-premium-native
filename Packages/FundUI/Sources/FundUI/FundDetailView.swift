import FundCore
import SwiftUI

/// 基金详情：头部行情、九项指标、溢折率 / 价格走势图。
@MainActor
public struct FundDetailView: View {
    private static let maxContentWidth: CGFloat = 860

    private let store: FundDetailStore
    private let isActive: Bool

    /// - Parameter isActive: App 在前台或弹窗已打开。重新激活时会补一次加载。
    public init(store: FundDetailStore, isActive: Bool) {
        self.store = store
        self.isActive = isActive
    }

    public var body: some View {
        PinnedHeaderScroll {
            DetailHeader(store: store)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: Self.maxContentWidth)
        } content: { width in
            content(plotHeight: width > 600 ? 280 : 190)
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: Self.maxContentWidth)
        }
        .refreshable { await store.refresh() }
        .noticeToast(store.notice, dismiss: store.dismissNotice)
        .task(id: isActive) {
            if isActive { await store.loadIfNeeded() }
        }
    }

    @ViewBuilder
    private func content(plotHeight: CGFloat) -> some View {
        switch store.phase {
        case .loading, .empty:
            LoadingState(text: "正在加载基金数据…")
        case .failed(let message):
            MessageState(icon: "exclamationmark", text: message, isRetrying: store.isRefreshing, retry: refresh)
        case .loaded:
            VStack(spacing: 10) {
                if let quote = store.quote { MetricsCard(quote: quote, store: store) }
                ChartCard(store: store, plotHeight: plotHeight)
                Button(action: refresh) {
                    Text(store.isRefreshing ? "刷新中" : (store.isStale ? "刷新失败，点击重试" : "点击刷新"))
                        .font(FundFont.small)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.isRefreshing)
                FootNote(text: "数据仅供参考，不构成投资建议。基金有风险，投资需谨慎。")
            }
        }
    }

    private func refresh() {
        Task { await store.refresh() }
    }
}

@MainActor
private struct DetailHeader: View {
    let store: FundDetailStore

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text(store.meta.fullName)
                        .font(FundFont.title)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 5) {
                        CodeTag(code: store.meta.code)
                        Text(store.meta.company)
                            .font(FundFont.small)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                VStack(alignment: .trailing, spacing: 1) {
                    Text("费率").font(FundFont.small).foregroundStyle(Theme.textTertiary)
                    Text(store.feeText).font(FundFont.label.weight(.bold)).foregroundStyle(Theme.textPrimary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    price
                    Spacer(minLength: 0)
                    premium
                }
                VStack(alignment: .leading, spacing: 6) {
                    price
                    premium
                }
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) { priceTexts }
                        .minimumScaleFactor(0.5)
                        .accessibilityElement(children: .combine)
                    premium
                        .minimumScaleFactor(0.5)
                }
            }
            if let quote = store.quote {
                Text((store.isStale ? "刷新失败 · " : "") + quote.sourceText)
                    .font(FundFont.small)
                    .foregroundStyle(store.isStale ? Theme.mild : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var price: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { priceTexts }
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var priceTexts: some View {
        Text(store.quote?.priceText ?? FundFormat.placeholder)
            .accessibilityLabel("价格 " + (store.quote?.priceText ?? FundFormat.placeholder))
            .font(FundFont.hero)
            .foregroundStyle(store.quote?.changeTone.priceColor ?? Theme.textPrimary)
            .lineLimit(1)
        Text(store.quote?.changeText ?? FundFormat.placeholder)
            .accessibilityLabel("涨跌幅 " + (store.quote?.changeText ?? FundFormat.placeholder))
            .font(FundFont.value)
            .foregroundStyle(store.quote?.changeTone.color ?? Theme.neutral)
            .lineLimit(1)
    }

    private var premium: some View {
        let tone = store.quote?.premiumTone ?? .flat
        return HStack(spacing: 5) {
            Text("溢折率").font(FundFont.small).foregroundStyle(Theme.textSecondary)
            Text(store.quote?.premiumText ?? FundFormat.placeholder)
                .font(FundFont.value)
                .foregroundStyle(tone.color)
        }
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private struct MetricsCard: View {
    let quote: DetailQuote
    let store: FundDetailStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("行情指标")
                .font(FundFont.section)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            AdaptiveRow {
                cell("开盘价", quote.openText)
                cell("最高价", quote.highText, Theme.up)
                cell("最低价", quote.lowText, Theme.down)
            }
            Divider().overlay(Theme.divider)
            AdaptiveRow {
                cell("昨收", quote.prevCloseText)
                cell(quote.referenceLabel, quote.referenceText)
                cell("成交额", quote.amountText)
            }
            Divider().overlay(Theme.divider)
            AdaptiveRow {
                cell("换手率", quote.turnoverText)
                cell("跟踪误差", store.trackingErrorText)
                cell("费率", store.feeText)
            }
        }
        .cardStyle()
    }

    private func cell(_ label: String, _ value: String, _ color: Color = Theme.textPrimary) -> some View {
        MetricView(label: label, value: value, color: color, alignment: .center)
    }
}
