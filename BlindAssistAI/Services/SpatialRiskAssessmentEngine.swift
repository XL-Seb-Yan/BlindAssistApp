import Foundation

enum AssistanceAction: String { case stopAndCheck, caution, requestMoreInformation, unknown }
struct SpatialRiskAssessment { let level: RiskLevel; let action: AssistanceAction; let evidence: String }
struct SpatialRiskAssessmentEngine {
    func assess(_ observation: SpatialObservation) -> SpatialRiskAssessment {
        guard !observation.sceneDescription.isEmpty else { return .init(level: .unknown, action: .unknown, evidence: "No usable scene description") }
        let hazards = observation.obstacles.filter { [.stairs, .step, .drop].contains($0.category) }
        if let hazard = hazards.first(where: { !$0.identificationUncertain && $0.imagePosition != .unknown }) {
            return .init(level: .medium, action: .stopAndCheck,
                         evidence: "\(hazard.source.rawValue) describes \(hazard.category.rawValue) at image \(hazard.imagePosition.rawValue). Potential change in footing; proximity unknown.")
        }
        if let hazard = hazards.first {
            return .init(level: .unknown, action: .stopAndCheck,
                         evidence: "Possible \(hazard.category.rawValue); identification or image position unresolved")
        }
        if let object = observation.obstacles.first {
            return .init(level: .unknown, action: .caution, evidence: "Language describes \(object.category.rawValue); obstacle status, distance and path are unverified")
        }
        return .init(level: .unknown, action: .requestMoreInformation, evidence: "No recognized object; absence of a detection does not establish safety")
    }
}
struct SpatialFeedbackGenerator {
    func make(_ observation: SpatialObservation, assessment: SpatialRiskAssessment) -> LocalizedText {
        let items = Array(observation.obstacles.sorted { priority($0.category) < priority($1.category) }.prefix(3))
        guard !items.isEmpty else {
            if assessment.action == .requestMoreInformation {
                return .init(traditionalChinese: "畫面入面嘅物件未確認到，可以再影一張。", simplifiedChinese: "画面中的物体尚未确认，可以再拍一张。", english: "No objects identified. Another image may help.")
            }
            return LocalizedText(traditionalChinese: "未能確認畫面有乜，請留意周圍環境。", simplifiedChinese: "无法确认画面中的物体，请留意周围环境。", english: "The objects in the image could not be identified. Please check your surroundings.")
        }
        let en = items.map { item -> String in
            let possible = item.identificationUncertain || [.stairs, .step, .drop].contains(item.category)
            let noun = englishName(item.category)
            let subject = possible ? "There may be " + noun : noun.prefix(1).uppercased() + noun.dropFirst() + " is visible"
            return subject + position(item.imagePosition, language: .english)
        }.joined(separator: ". ")
        let cn = items.map { position($0.imagePosition, language: .simplifiedChinese) + (($0.identificationUncertain || [.stairs, .step, .drop].contains($0.category)) ? "可能有" : "有") + name($0.category, traditional: false) }.joined(separator: "，")
        let hk = items.map { position($0.imagePosition, language: .traditionalChinese) + (($0.identificationUncertain || [.stairs, .step, .drop].contains($0.category)) ? "可能有" : "有") + name($0.category, traditional: true) }.joined(separator: "，")
        let stop = assessment.action == .stopAndCheck
        return LocalizedText(traditionalChinese: "畫面" + hk + (stop ? "。停低先，確認清楚周圍環境。" : "，留意周圍環境。"), simplifiedChinese: "画面" + cn + (stop ? "，请暂停并确认周围环境。" : "，请留意周围环境。"), english: en + (stop ? ". Please pause and check your surroundings." : ". Please check your surroundings."))
    }
    func objectList(_ observation: SpatialObservation, language: AppLanguage) -> String {
        observation.obstacles.map { item in
            let location = position(item.imagePosition, language: language)
            if language == .english {
                let label = item.identificationUncertain ? "possibly " : ""
                return label + englishName(item.category) + (location.isEmpty ? " (position unknown)" : location)
            }
            let hk = language == .traditionalChinese
            let label = (item.identificationUncertain ? "可能有" : "有") + name(item.category, traditional: hk)
            if item.imagePosition == .unknown {
                return label + (hk ? "（位置未確認）" : "（位置未知）")
            }
            return (hk ? "畫面" : "画面") + location + label
        }.joined(separator: language == .english ? ", " : "，")
    }
    private func priority(_ c: ObstacleCategory) -> Int { switch c { case .stairs, .step, .drop: return 0; case .vehicle: return 1; default: return 2 } }
    private func englishName(_ c: ObstacleCategory) -> String { switch c { case .step: return "a step"; case .chair: return "a chair"; case .table: return "a table"; case .person: return "a person"; case .vehicle: return "a vehicle"; case .obstacle: return "an obstacle"; case .drop: return "a drop"; case .stairs: return "stairs" } }
    private func name(_ c: ObstacleCategory, traditional: Bool) -> String {
        switch c { case .step: return traditional ? "梯級" : "台阶"; case .chair: return traditional ? "張櫈" : "一把椅子"; case .stairs: return traditional ? "樓梯" : "楼梯"; case .vehicle: return traditional ? "車" : "车辆"; case .drop: return traditional ? "落差" : "落差"; case .obstacle: return traditional ? "障礙物" : "障碍物"; case .table: return traditional ? "張枱" : "一张桌子"; case .person: return traditional ? "人" : "一个人" }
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
