import FundCore
import SwiftUI

/// 「涨了吗」列表：指数切换、溢价中位数趋势、状态行与基金卡片。
@MainActor
public struct FundListView: View {
    private let model: FundAppModel
    private let selectedCode: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameter selectedCode: 多栏布局中右侧正在展示的基金，对应卡片会高亮。
    public init(model: FundAppModel, selectedCode: String? = nil) {
        self.model = model
        self.selectedCode = selectedCode
    }

    private var store: FundListStore { model.list }

    public var body: some View {
        PinnedHeaderScroll {
            VStack(spacing: 8) {
                SegmentPicker(
                    items: IndexSlug.allCases,
                    selection: store.selectedIndex,
                    title: \.title,
                    showsIndicator: true,
                    select: model.selectIndex
                )
                TrendCard(title: store.selectedIndex.title, chart: store.currentTrend)
                StatusRow(store: store)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 4)
        } content: { _ in
            content
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
        }
        .refreshable { await store.refresh(manual: true) }
        .noticeToast(store.notice, dismiss: store.dismissNotice)
    }

    @ViewBuilder
    private var content: some View {
        switch store.phase {
        case .loading:
            LoadingState(text: "正在加载行情数据…")
        case .failed(let message):
            MessageState(icon: "exclamationmark", text: message, isRetrying: store.isRefreshing, retry: refresh)
        case .empty:
            MessageState(icon: "tray", text: "暂无基金数据", isRetrying: store.isRefreshing, retry: refresh)
        case .loaded:
            VStack(spacing: 10) {
                HStack {
                    Text("按溢折率从低到高排序")
                    Spacer()
                    Text("\(store.currentCards.count) 只")
                }
                .font(FundFont.small)
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, 4)

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(store.currentCards) { card in
                        Button { model.open(card.id) } label: {
                            FundCardView(card: card)
                        }
                        .buttonStyle(FundCardButtonStyle(isSelected: card.id == selectedCode))
                        .accessibilityHint("查看基金详情")
                        .accessibilityAddTraits(card.id == selectedCode ? .isSelected : [])
                    }
                }

                Text("最后更新 \(store.lastUpdateText) · 数据仅供参考")
                    .font(FundFont.small)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 6)
                FootNote(text: "数据来源：腾讯财经行情、QDII Lens。数据仅供参考，不构成投资建议。基金有风险，投资需谨慎。")
            }
        }
    }

    /// 宽度允许时自动多列，窄窗口保持单列。
    private var columns: [GridItem] {
        typeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 280), spacing: 10, alignment: .top)]
    }

    private func refresh() {
        Task { await store.refresh(manual: true) }
    }
}

private struct TrendCard: View {
    let title: String
    let chart: TrendChart?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top))
        VStack(alignment: .leading, spacing: 6) {
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(title) · 溢价中位数")
                        .font(FundFont.label.weight(.bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(chart?.rangeText ?? TrendChart.emptyRangeText)
                        .font(FundFont.small)
                        .foregroundStyle(Theme.textTertiary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(chart?.currentText ?? FundFormat.placeholder)
                    .font(FundFont.value)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(chart?.currentTone.color ?? Theme.neutral)
            }
            Group {
                if let chart {
                    TrendBars(chart: chart)
                } else {
                    Text("暂无趋势数据")
                        .font(FundFont.small)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 38)
        }
        .cardStyle(padding: 10)
        .accessibilityElement(children: .combine)
    }
}

/// 60 根细柱：含负值时零轴居中，否则从底部起算；仅最后一根不透明。
private struct TrendBars: View {
    let chart: TrendChart

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(chart.bars.count)
            let baseline = chart.isCentered ? size.height / 2 : size.height
            for bar in chart.bars {
                let height = size.height * bar.height
                let rect = CGRect(
                    x: CGFloat(bar.id) * step,
                    y: bar.isUp ? baseline - height : baseline,
                    width: max(step - 1, 1),
                    height: height
                )
                let color = bar.isUp ? Theme.up : Theme.down
                context.fill(Path(rect), with: .color(color.opacity(bar.isLast ? 1 : 0.32)))
            }
        }
        .accessibilityHidden(true)
    }
}

@MainActor
private struct StatusRow: View {
    let store: FundListStore

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 5))
        layout {
            HStack(spacing: 5) {
                Circle()
                    .fill(store.isTrading ? Theme.down : Theme.textTertiary)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(store.isTrading ? "交易中" : "非交易时段")
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Button {
                Task { await store.refresh(manual: true) }
            } label: {
                Text("更新 \(store.lastUpdateText) · \(action)")
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(store.isStale ? Theme.mild : Theme.textSecondary)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
        }
        .font(FundFont.small)
        .foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private var action: String {
        if store.isRefreshing { return "刷新中" }
        return store.isStale ? "刷新失败，点击重试" : "点击刷新"
    }
}
