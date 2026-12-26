import Foundation

/// 页面主体状态。
public enum LoadPhase: Equatable, Sendable {
    case loading
    case failed(String)
    case empty
    case loaded
}

/// 一次性轻提示。
public struct Notice: Equatable, Identifiable, Sendable {
    public let id: Int
    public let text: String
}

/// 记录辅助数据的加载进度：成功的不再请求，失败的等手动刷新或跨天再试。
struct LoadLedger<Key: Hashable> {
    private var succeeded: Set<Key> = []
    private var failed: Set<Key> = []

    func pending(in keys: [Key]) -> [Key] {
        keys.filter { !succeeded.contains($0) && !failed.contains($0) }
    }

    mutating func succeed(_ key: Key) { succeeded.insert(key) }
    mutating func fail(_ key: Key) { failed.insert(key) }
    mutating func retryFailures() { failed.removeAll() }
}
