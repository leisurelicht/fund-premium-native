import FundCore
import FundUI
import SwiftUI

/// 按水平尺寸类别与实际可用宽度选择布局：放得下两栏时用列表 + 常驻详情，否则用导航栈。
/// 不判断机型与屏幕方向，iPhone、iPad 分屏与 iPhone Duo 展开 / 合上走同一套规则。
/// 两种布局共用 `model.path`，尺寸变化时当前基金不会丢失。
@MainActor
struct RootView: View {
    @Bindable var model: FundAppModel

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var width: ContainerWidth?

    var body: some View {
        Group {
            if isSplit {
                splitLayout
            } else {
                stackLayout
            }
        }
        .tint(Theme.accent)
        .onGeometryChange(for: ContainerWidth.self) { proxy in
            ContainerWidth(
                full: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                usable: proxy.size.width
            )
        } action: { width = $0 }
        .onChange(of: isSplit) {
            // 离开双栏时系统会把可见性改成只剩详情，再次进入双栏要恢复列表栏。
            columnVisibility = .all
        }
        .onChange(of: isListVisible, initial: true) { _, visible in
            model.setListVisible(visible)
        }
        .onChange(of: model.list.lastUpdate) {
            if isSplit { model.syncFeaturedDetail() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: model.setActive(true)
            case .background: model.setActive(false)
            default: break // 切换器、通知中心等短暂状态不打断轮询
            }
        }
        .sensoryFeedback(trigger: model.list.isRefreshing) { _, isRefreshing in
            isRefreshing ? .impact(weight: .light) : nil
        }
    }

    private var isSplit: Bool {
        sizeClass == .regular && (width?.fitsTwoColumns ?? true)
    }

    private var isListVisible: Bool {
        isSplit ? columnVisibility != .detailOnly : model.path.isEmpty
    }

    private var stackLayout: some View {
        NavigationStack(path: $model.path) {
            FundListView(model: model)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: String.self) { code in
                    detail(for: code)
                        .toolbar(.visible, for: .navigationBar)
                }
        }
    }

    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            FundListView(model: model, selectedCode: model.featuredCode)
                // 双栏的导航栏承载系统侧边栏按钮，只移除标题。
                .navigationBarTitleDisplayMode(.inline)
                .navigationSplitViewColumnWidth(min: 280, ideal: width?.sidebar ?? 380, max: 480)
        } detail: {
            if let code = model.featuredCode {
                detail(for: code)
            } else {
                placeholder
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func detail(for code: String) -> some View {
        if let store = model.detail(for: code) {
            FundDetailView(store: store, isActive: model.isActive)
                .id(code)
                .navigationTitle("基金详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("刷新", systemImage: "arrow.clockwise") {
                            Task { await store.refresh() }
                        }
                        .disabled(store.isRefreshing)
                    }
                }
        } else {
            ContentUnavailableView("未找到该基金信息", systemImage: "exclamationmark.magnifyingglass")
        }
    }

    private var placeholder: some View {
        ContentUnavailableView {
            Label("基金详情", systemImage: "chart.bar.xaxis")
        } description: {
            Text("行情加载后，将在这里显示所选基金的详情")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }
}

/// 容器宽度与由此得出的分栏规则。
private struct ContainerWidth: Equatable {
    /// 含左右安全区的完整宽度。
    var full: CGFloat
    /// 扣除左右安全区后的可用宽度。iPhone Duo 的竖直工具栏只占一侧，左右并不对称。
    var usable: CGFloat

    /// 详情栏不足约 320 pt 时，系统会自行收起列表栏，这时改用单栏。
    var fitsTwoColumns: Bool { usable - sidebar >= 320 }

    /// 中等宽度时两栏各占一半，折叠屏的折痕正好落在分栏线上；更宽时把空间留给图表。
    var sidebar: CGFloat { full < 1000 ? min(max(full / 2, 280), 480) : 380 }
}
