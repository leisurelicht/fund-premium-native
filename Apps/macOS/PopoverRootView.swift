import AppKit
import FundCore
import FundUI
import SwiftUI

/// 弹窗内容：列表始终保留在底层，进入详情再返回时滚动位置不变。
@MainActor
struct PopoverRootView: View {
    let model: FundAppModel

    var body: some View {
        let detail = model.path.last.flatMap { model.detail(for: $0) }
        ZStack {
            VStack(spacing: 0) {
                listBar
                FundListView(model: model)
            }
            .disabled(detail != nil)
            .accessibilityHidden(detail != nil)

            if let detail {
                VStack(spacing: 0) {
                    detailBar(detail)
                    FundDetailView(store: detail, isActive: model.isActive)
                }
                .background(Theme.page)
                // 退回后立刻打开另一只基金时，不复用上一只的滚动位置与加载任务。
                .id(detail.meta.code)
                .transition(.move(edge: .trailing))
            }
        }
        .clipped()
        .background(Theme.page)
        .animation(.easeOut(duration: 0.18), value: model.path)
        .onChange(of: model.path.isEmpty, initial: true) { _, isEmpty in
            model.setListVisible(isEmpty)
        }
    }

    private var listBar: some View {
        BarLayout(title: "涨了吗") {
            EmptyView()
        } trailing: {
            BarButton(title: "刷新", icon: "arrow.clockwise", isBusy: model.list.isRefreshing) {
                Task { await model.list.refresh(manual: true) }
            }
            .keyboardShortcut(model.path.isEmpty ? KeyboardShortcut("r") : nil)
            BarButton(title: "退出涨了吗", icon: "power") { NSApp.terminate(nil) }
        }
    }

    private func detailBar(_ store: FundDetailStore) -> some View {
        BarLayout(title: "基金详情") {
            BarButton(title: "返回列表", icon: "chevron.left") { model.path = [] }
                .keyboardShortcut("[")
        } trailing: {
            BarButton(title: "刷新", icon: "arrow.clockwise", isBusy: store.isRefreshing) {
                Task { await store.refresh() }
            }
            .keyboardShortcut("r")
        }
    }
}

private struct BarLayout<Leading: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.title)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 4) {
                leading()
                Spacer()
                trailing()
            }
        }
        .frame(height: 28)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

private struct BarButton: View {
    let title: String
    let icon: String
    var isBusy = false
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: icon).font(.system(size: 13, weight: .medium))
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isBusy)
        .help(title)
        .accessibilityLabel(title)
    }
}
