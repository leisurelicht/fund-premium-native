import FundCore
import SwiftUI

extension View {
    func cardStyle(padding: CGFloat = 12, fill: Color = Theme.card, border: Color = Theme.border) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1)
            }
    }

    /// 底部轻提示，自动消失。
    func noticeToast(_ notice: Notice?, dismiss: @escaping @MainActor (Notice.ID) -> Void) -> some View {
        overlay(alignment: .bottom) {
            if let notice {
                Text(notice.text)
                    .font(FundFont.label.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.bottom, 24)
                    .transition(.opacity)
                    .task(id: notice.id) {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { dismiss(notice.id) }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: notice)
    }
}

/// 高度充足时固定头部、内容滚动；高度不足（手机横屏、超大字体）时头部随内容滚动。
struct PinnedHeaderScroll<Header: View, Content: View>: View {
    @ViewBuilder var header: () -> Header
    /// 参数为可用宽度。
    @ViewBuilder var content: (CGFloat) -> Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { proxy in
            let isPinned = proxy.size.height >= 460 && !typeSize.isAccessibilitySize
            ScrollView {
                VStack(spacing: 0) {
                    if !isPinned { header() }
                    content(proxy.size.width)
                }
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if isPinned {
                    header()
                        .frame(maxWidth: .infinity)
                        .background(Theme.page)
                }
            }
        }
        .background(Theme.page)
    }
}

/// 分段切换，激活项为白色卡片。
struct SegmentPicker<Item: Hashable>: View {
    let items: [Item]
    let selection: Item
    let title: (Item) -> String
    var showsIndicator = false
    let select: @MainActor (Item) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// 超大字体时每行最多两项，避免标题被截断。
    private var rows: [[Item]] {
        guard typeSize.isAccessibilitySize, items.count > 2 else { return [items] }
        return stride(from: 0, to: items.count, by: 2).map { Array(items[$0..<min($0 + 2, items.count)]) }
    }

    var body: some View {
        Group {
            // 单行时不能多包一层 VStack，否则按理想宽度显示时各项会被强制等宽而缩小文字。
            if rows.count == 1 {
                row(items)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows, id: \.self) { row($0) }
                }
            }
        }
        .padding(3)
        .background(Theme.segment, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func row(_ items: [Item]) -> some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                let isSelected = item == selection
                Button {
                    select(item)
                } label: {
                    VStack(spacing: 3) {
                        Text(title(item))
                            .font(FundFont.label.weight(isSelected ? .bold : .semibold))
                            .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if showsIndicator {
                            Capsule()
                                .fill(isSelected ? Theme.accent : Color.clear)
                                .frame(width: 12, height: 2)
                        }
                    }
                    .padding(.vertical, 7)
                    // 指数栏在窄列表栏里每项只有约 60 pt，留白过大会让各项缩成不同字号。
                    .padding(.horizontal, showsIndicator ? 2 : 8)
                    .frame(maxWidth: .infinity)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Theme.segmentActive)
                                .shadow(color: .black.opacity(0.05), radius: 4, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

struct CodeTag: View {
    let code: String

    var body: some View {
        Text(code)
            .font(FundFont.small.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Theme.neutral)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 3))
    }
}

struct SubscriptionBadge: View {
    let status: SubscriptionStatus

    var body: some View {
        Text(status.label)
            .font(FundFont.small.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(status.color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(status.fill, in: RoundedRectangle(cornerRadius: 3))
    }
}

/// 标签在上、数值在下；超大字体时改为左右一行，放不下再换行。
struct MetricView: View {
    let label: String
    let value: String
    var color = Theme.textPrimary
    var alignment = HorizontalAlignment.leading

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        labelText
                        Spacer()
                        valueText
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        labelText
                        valueText
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: alignment, spacing: 2) {
                    labelText
                    valueText
                }
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View {
        Text(label).font(FundFont.small).foregroundStyle(Theme.textTertiary).lineLimit(1)
    }

    private var valueText: some View {
        Text(value).font(FundFont.value).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// 常规字号横向等分，超大字体时纵向排列。
struct AdaptiveRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        layout { content() }
    }
}

struct LoadingState: View {
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text(text).font(FundFont.body).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 72)
        .accessibilityElement(children: .combine)
    }
}

struct MessageState: View {
    let icon: String
    let text: String
    let isRetrying: Bool
    let retry: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.warning)
                .frame(width: 44, height: 44)
                .background(Theme.warningFill, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(FundFont.body)
                .foregroundStyle(Theme.neutral)
                .multilineTextAlignment(.center)
            Button(isRetrying ? "重试中…" : "重试", action: retry)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
                .disabled(isRetrying)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 64)
    }
}

struct FootNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(FundFont.small)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(3)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.note, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
