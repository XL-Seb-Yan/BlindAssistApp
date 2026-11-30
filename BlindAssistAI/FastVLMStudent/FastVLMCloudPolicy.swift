import Foundation

/// 决定什么时候需要豆包补充描述。
/// 这只是请求调度，不是判断环境是否安全的算法。
struct FastVLMCloudPolicy {
    let consecutiveUncertainRequired: Int
    let cooldownSeconds: TimeInterval
    let periodicSeconds: TimeInterval
    let maxRequestsPerSession: Int

    static let classroom = FastVLMCloudPolicy(
        consecutiveUncertainRequired: 2,
        cooldownSeconds: 30,
        periodicSeconds: 60,
        maxRequestsPerSession: 8
    )

    /// 限制昂贵的云端调用，不能仅靠 iPhone 限流；服务器还需要验证用户和设置额度。
    func shouldRequestCloud(
        uncertainCount: Int,
        secondsSinceLastRequest: TimeInterval,
        requestCount: Int,
        inFlight: Bool,
        requestedByUser: Bool
    ) -> Bool {
        guard !inFlight, requestCount < maxRequestsPerSession else {
            return false
        }
        // 首次主动点击“Ask Doubao”允许立即分析；后续请求仍受冷却时间限制。
        if requestedByUser && requestCount == 0 { return true }
        guard secondsSinceLastRequest >= cooldownSeconds else { return false }
        if requestedByUser { return true }
        if uncertainCount >= consecutiveUncertainRequired { return true }
        if secondsSinceLastRequest >= periodicSeconds { return true }
        return false
    }
}
