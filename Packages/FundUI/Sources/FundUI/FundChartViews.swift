import Charts
import FundCore
import SwiftUI

@MainActor
struct ChartCard: View {
    let store: FundDetailStore
    let plotHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    title
                    Spacer(minLength: 8)
                    picker.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    title
                    picker
                }
            }
            switch store.chartMode {
            case .premium: premium
            case .price: price
            }
            Divider().overlay(Theme.divider)
            Text("数据来源：腾讯财经、QDII Lens，仅供参考")
                .font(FundFont.small)
                .foregroundStyle(Theme.textTertiary)
        }
        .cardStyle()
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(store.chartMode.title)
                .font(FundFont.section)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text("\(dayCount) 个交易日")
                .font(FundFont.small)
                .foregroundStyle(Theme.textTertiary)
        }
    }

    private var dayCount: Int {
        switch store.chartMode {
        case .premium: store.premiumChart?.bars.count ?? 0
        case .price: store.priceChart?.candles.count ?? 0
        }
    }

    private var picker: some View {
        SegmentPicker(
            items: ChartMode.allCases,
            selection: store.chartMode,
            title: \.tabTitle,
            select: { store.chartMode = $0 }
        )
    }

    @ViewBuilder
    private var premium: some View {
        if let chart = store.premiumChart {
            let status = (store.premiumChartRefreshFailed ? "溢折率走势刷新失败 · " : "") + "截至 " + chart.asOfDate
            Text(status)
                .font(FundFont.small)
                .foregroundStyle(store.premiumChartRefreshFailed ? Theme.mild : Theme.textSecondary)
            AdaptiveRow {
                MetricView(label: "溢折率", value: chart.latestText, color: chart.latestTone.color)
                MetricView(label: "均值", value: chart.averageText)
                MetricView(label: "区间", value: chart.rangeText, color: Theme.neutral)
            }
            AxisFrame(axis: chart.axis, height: plotHeight) { PremiumPlot(chart: chart) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("溢折率走势图")
                .accessibilityValue("\(status)，溢折率 \(chart.latestText)，均值 \(chart.averageText)，区间 \(chart.rangeText)")
        } else {
            placeholder(store.premiumChartRefreshFailed ? "溢折率走势暂不可用，请稍后刷新" : "暂无溢价历史数据")
        }
    }

    @ViewBuilder
    private var price: some View {
        if let chart = store.priceChart {
            let status = (store.priceChartRefreshFailed ? "日 K 刷新失败 · " : "") + "截至 " + chart.asOfDate
            Text(status)
                .font(FundFont.small)
                .foregroundStyle(store.priceChartRefreshFailed ? Theme.mild : Theme.textSecondary)
            AdaptiveRow {
                MetricView(label: "收盘价", value: chart.latestText, color: chart.latestTone.priceColor)
                MetricView(label: "区间", value: chart.rangeText, color: Theme.neutral)
            }
            AxisFrame(axis: chart.axis, height: plotHeight) { CandlePlot(chart: chart) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("价格走势图")
                .accessibilityValue("\(status)，收盘价 \(chart.latestText)，区间 \(chart.rangeText)")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { movingAverages(chart) }
                VStack(alignment: .leading, spacing: 4) { movingAverages(chart) }
            }
            .font(FundFont.small)
            .foregroundStyle(Theme.textSecondary)
        } else {
            placeholder(store.priceChartRefreshFailed ? "日 K 暂不可用，请稍后刷新" : "暂无价格数据")
        }
    }

    @ViewBuilder
    private func movingAverages(_ chart: PriceChart) -> some View {
        Text("MA5 \(chart.ma5Text)")
        Text("MA10 \(chart.ma10Text)")
        Text("MA20 \(chart.ma20Text)")
    }

    private func placeholder(_ text: String) -> some View {
        VStack(spacing: 10) {
            if store.hasLoadedCharts {
                Text(text)
            } else {
                ProgressView()
                Text("正在加载图表…")
            }
        }
        .font(FundFont.label)
        .foregroundStyle(Theme.textTertiary)
        .frame(maxWidth: .infinity)
        .frame(height: plotHeight)
    }
}

/// 左侧最大 / 中间 / 最小刻度，下方起 / 中 / 末日期。
private struct AxisFrame<Plot: View>: View {
    let axis: ChartAxis
    let height: CGFloat
    @ViewBuilder var plot: () -> Plot

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
            GridRow {
                VStack(alignment: .leading, spacing: 0) {
                    Text(axis.maxText)
                    Spacer(minLength: 0)
                    Text(axis.midText)
                    Spacer(minLength: 0)
                    Text(axis.minText)
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: height)
                plot()
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
            }
            GridRow {
                Color.clear.frame(width: 0, height: 0)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(axis.startDate)
                        Spacer(minLength: 0)
                        Text(axis.midDate)
                        Spacer(minLength: 0)
                        Text(axis.endDate)
                    }
                    HStack {
                        Text(axis.startDate)
                        Spacer(minLength: 0)
                        Text(axis.endDate)
                    }
                }
            }
        }
        .font(FundFont.small)
        .foregroundStyle(Theme.textTertiary)
        .lineLimit(1)
        // 刻度再大就会挤掉绘图区；完整数值由上方指标与旁白提供。
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

private struct PremiumPlot: View {
    let chart: PremiumChart

    var body: some View {
        Chart {
            RuleMark(y: .value("零轴", 0.0))
                .foregroundStyle(Theme.zeroLine)
                .lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(chart.bars) { bar in
                RectangleMark(
                    xStart: .value("起", Double(bar.id) - 0.32),
                    xEnd: .value("止", Double(bar.id) + 0.32),
                    yStart: .value("零轴", 0.0),
                    yEnd: .value("溢折率", bar.drawnValue)
                )
                .foregroundStyle(bar.isUp ? Theme.up : Theme.down)
                .opacity(bar.isLast ? 1 : 0.72)
            }
        }
        .plotFrame(axis: chart.axis, count: chart.bars.count)
    }
}

private struct CandlePlot: View {
    let chart: PriceChart

    var body: some View {
        Chart {
            ForEach(1..<4, id: \.self) { step in
                RuleMark(y: .value("网格", chart.axis.min + (chart.axis.max - chart.axis.min) * (Double(step) / 4)))
                    .foregroundStyle(Theme.grid)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(chart.candles) { candle in
                let color = candle.isUp ? Theme.up : Theme.down
                RuleMark(
                    x: .value("日期", Double(candle.id)),
                    yStart: .value("最低", candle.low),
                    yEnd: .value("最高", candle.high)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1))
                RectangleMark(
                    xStart: .value("起", Double(candle.id) - 0.34),
                    xEnd: .value("止", Double(candle.id) + 0.34),
                    yStart: .value("实体下沿", candle.bodyLow),
                    yEnd: .value("实体上沿", candle.bodyHigh)
                )
                .foregroundStyle(color)
            }
        }
        .plotFrame(axis: chart.axis, count: chart.candles.count)
    }
}

private extension View {
    func plotFrame(axis: ChartAxis, count: Int) -> some View {
        self
            .chartXScale(domain: -0.5...(Double(count) - 0.5))
            .chartYScale(domain: axis.min...axis.max)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .background(Theme.plot, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
