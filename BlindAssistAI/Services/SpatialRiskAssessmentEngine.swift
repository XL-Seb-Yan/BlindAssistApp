import Foundation

enum AssistanceAction: String { case stopAndCheck, caution, requestMoreInformation, unknown }
struct SpatialRiskAssessment {
    let level: RiskLevel
    let action: AssistanceAction
    let evidence: String
}
struct SpatialRiskAssessmentEngine {
    func assess(_ observation: SpatialObservation) -> SpatialRiskAssessment {
        guard !observation.isUncertain, !observation.obstacles.isEmpty else {
            return SpatialRiskAssessment(level: .unknown, action: .requestMoreInformation, evidence: "Insufficient or uncertain visual evidence")
        }
        let positionsByCategory = Dictionary(grouping: observation.obstacles, by: { $0.category })
        if positionsByCategory.values.contains(where: { Set($0.map { $0.imagePosition }.filter { $0 != .unknown }).count > 1 }) {
            return SpatialRiskAssessment(level: .unknown, action: .requestMoreInformation, evidence: "Conflicting object positions")
        }
        // Coarse language output alone cannot establish proximity or collision risk.
        let credible = observation.obstacles.filter { $0.source == .detector && $0.boundingBox != nil && ($0.confidence ?? 0) >= 0.7 }
        guard let first = credible.first else {
            return SpatialRiskAssessment(level: .unknown, action: .requestMoreInformation, evidence: "No independently localized evidence")
        }
        return SpatialRiskAssessment(level: .medium, action: .caution, evidence: "Detector observed \(first.category.rawValue); distance and path are unknown")
    }
}
struct SpatialFeedbackGenerator {
    func make(_ observation: SpatialObservation, assessment: SpatialRiskAssessment) -> LocalizedText {
        let sorted = observation.obstacles.sorted { priority($0.category) < priority($1.category) }
        let items = Array(sorted.prefix(3))
        let en = items.map { "possible \($0.category.rawValue)" + position($0.imagePosition, language: .english) }.joined(separator: ", ")
        let cn = items.map { position($0.imagePosition, language: .simplifiedChinese) + "可能有" + name($0.category, traditional: false) }.joined(separator: "，")
        let hk = items.map { position($0.imagePosition, language: .traditionalChinese) + "可能有" + name($0.category, traditional: true) }.joined(separator: "，")
        return LocalizedText(traditionalChinese: (hk.isEmpty ? "未能確認畫面內容" : "畫面" + hk) + "。停低先，確認周圍環境。",
                             simplifiedChinese: (cn.isEmpty ? "无法确认画面内容" : "画面" + cn) + "。请暂停并核实周围环境。",
                             english: (en.isEmpty ? "The image could not be assessed reliably" : "In the image: " + en) + ". Please pause and check your surroundings.")
    }
    private func priority(_ c: ObstacleCategory) -> Int { switch c { case .stairs, .drop: return 0; case .vehicle: return 1; default: return 2 } }
    private func name(_ c: ObstacleCategory, traditional: Bool) -> String {
        switch c { case .chair: return traditional ? "櫈" : "椅子"; case .stairs: return traditional ? "樓梯" : "楼梯"; case .vehicle: return traditional ? "車輛" : "车辆"; case .drop: return traditional ? "高度變化" : "高度变化"; case .obstacle: return traditional ? "障礙物" : "障碍物" }
    }
    private func position(_ p: HorizontalPosition, language: AppLanguage) -> String {
        switch (p, language) {
        case (.left, .english): return " on the left"; case (.center, .english): return " in the center"; case (.right, .english): return " on the right"; case (_, .english): return ""
        case (.left, .traditionalChinese): return "左邊"; case (.center, .traditionalChinese): return "中間"; case (.right, .traditionalChinese): return "右邊"
        case (.left, .simplifiedChinese): return "左侧"; case (.center, .simplifiedChinese): return "中央"; case (.right, .simplifiedChinese): return "右侧"
        default: return "中"
        }
    }
}
