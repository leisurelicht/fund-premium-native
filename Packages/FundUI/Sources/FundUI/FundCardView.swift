import FundCore
import SwiftUI

struct FundCardView: View {
    let card: FundCard

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            Divider().overlay(Theme.divider)
            AdaptiveRow {
                MetricView(label: "溢折率", value: card.premiumText, color: card.premiumTone.color)
                MetricView(label: card.referenceLabel, value: card.referenceText)
                MetricView(label: "成交额", value: card.amountText)
            }
            footer
            Text(card.quoteTimeText)
                .font(FundFont.small)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 5) {
                Text(card.meta.fullName)
                    .font(FundFont.name)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { codeAndStatus; company }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) { codeAndStatus }
                        company
                    }
                    VStack(alignment: .leading, spacing: 4) { codeAndStatus; company }
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 1) {
                Text(card.priceText)
                    .accessibilityLabel("价格 \(card.priceText)")
                    .font(FundFont.price)
                    .foregroundStyle(card.changeTone.priceColor)
                Text(card.changeText)
                    .accessibilityLabel("涨跌幅 \(card.changeText)")
                    .font(FundFont.label.weight(.semibold))
                    .foregroundStyle(card.changeTone.color)
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private var codeAndStatus: some View {
        CodeTag(code: card.meta.code)
        if let status = card.subscription { SubscriptionBadge(status: status) }
    }

    private var company: some View {
        Text(card.meta.company)
            .font(FundFont.small)
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                footTexts
                Spacer(minLength: 0)
                detailLink
            }
            VStack(alignment: .leading, spacing: 4) {
                footTexts
                detailLink
            }
        }
        .font(FundFont.small)
        .foregroundStyle(Theme.textSecondary)
    }

    @ViewBuilder
    private var footTexts: some View {
        Text("跟踪误差 \(card.trackingErrorText)").lineLimit(1)
        Text("费率 \(card.feeText)").lineLimit(1)
    }

    private var detailLink: some View {
        HStack(spacing: 2) {
            Text("详情")
            Image(systemName: "chevron.right").imageScale(.small)
        }
        .foregroundStyle(Theme.accent)
        .accessibilityHidden(true)
    }
}

struct FundCardButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.cardStyle(
            fill: configuration.isPressed ? Theme.cardPressed : Theme.card,
            border: isSelected ? Theme.accent : Theme.border
        )
    }
}
