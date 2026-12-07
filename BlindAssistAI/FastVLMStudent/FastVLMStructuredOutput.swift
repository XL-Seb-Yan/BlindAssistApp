import Foundation

/// FastVLM 0.5B 只负责给出可见场景的简短观察，不直接判断能否安全通行。
/// JSON 的字段刻意控制在四个，降低小模型漏字段、输出被截断的概率。
enum FastVLMJSONPrompt {
    static let observation = """
    Look at this image. Reply with ONLY one compact JSON object, on one line.
    Keys: scene, hazard, position, uncertain.
    scene: 2 to 6 English words describing what is visible.
    hazard: exactly one of stairs, drop, vehicle, obstacle, none, unknown.
    position: exactly one of left, center, right, unknown; IMAGE position, not a walking direction.
    uncertain: true if the scene is unclear or you cannot identify a hazard reliably, otherwise false.
    Example: {"scene":"stairs near a doorway","hazard":"stairs","position":"center","uncertain":false}
    Do not invent unseen objects, distances, safe routes, or navigation instructions.
    No Markdown, no explanation, no trailing text.
    """
}

/// FastVLM 生成 JSON 字符串后，先转成强类型的观察对象。
struct FastVLMObservation: Decodable {
    let scene: String
    let hazard: String
    let position: String
    let uncertain: Bool
}

/// 将不受信任的模型文本解码并验证枚举值。
/// 注意：JSON 格式正确不意味着模型观察真实或可靠。
enum FastVLMObservationParser {
    private static let hazards: Set<String> = [
        "stairs", "drop", "vehicle", "obstacle", "none", "unknown"
    ]
    private static let positions: Set<String> = [
        "left", "center", "right", "unknown"
    ]

    static func parse(_ raw: String) -> FastVLMObservation? {
        // 容忍模型偶尔附带 Markdown code fence 或开头的解释性文字。
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}"), start <= end else { return nil }
        let objectText = String(raw[start...end])
        guard let data = objectText.data(using: .utf8),
              let observation = try? JSONDecoder().decode(FastVLMObservation.self, from: data)
        else { return nil }

        let scene = observation.scene.trimmingCharacters(in: .whitespacesAndNewlines)
        let hazard = observation.hazard.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let position = observation.position.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !scene.isEmpty, scene.count <= 120,
              hazards.contains(hazard), positions.contains(position) else { return nil }

        // 若模型给出未经验证的安全通行结论，直接视为无效观察。
        let forbidden = ["safe to walk", "safe to proceed", "no hazards", "go forward", "turn left", "turn right"]
        if forbidden.contains(where: { scene.lowercased().contains($0) }) { return nil }

        return FastVLMObservation(scene: scene, hazard: hazard,
                                  position: position, uncertain: observation.uncertain)
    }
}

/// 根据单帧观察给出*未经验证*的潜在风险提示。
/// 这里不是安全认证：画面看不到危险，不代表环境安全。
/// 不生成左右绕行或继续向前的指令；direction 始终 unknown。
enum FastVLMRiskAdapter {
    static func convert(_ observation: FastVLMObservation?) -> VisionAnalysisResult {
        guard let observation else { return unknownResult() }
        let hazard = observation.hazard
        let position = observation.position

        // 发现潜在危险时做保守提示；其他情况保持 unknown，避免虚假的“低风险”。
        let level: RiskLevel
        if observation.uncertain || hazard == "unknown" || hazard == "none" {
            level = .unknown
        } else if ["stairs", "drop", "vehicle"].contains(hazard) && position == "center" {
            level = .high
        } else if ["stairs", "drop", "vehicle", "obstacle"].contains(hazard) {
            level = .medium
        } else {
            level = .unknown
        }

        let label = hazardNames(hazard)
        let place = locationNames(position)
        let descriptionCN = level == .unknown
            ? "画面无法可靠判断是否存在障碍"
            : "画面\(place.simplified)可能有\(label.simplified)"
        let descriptionHK = level == .unknown
            ? "未能可靠確認畫面有冇障礙"
            : "畫面\(place.traditional)可能有\(label.traditional)"
        let descriptionEN = observation.scene

        let messageCN = level == .unknown
            ? "无法确认画面中的潜在风险，请自行核实周围环境。"
            : "\(descriptionCN)。请先核实周围环境，不能据此判断安全路线。"
        let messageHK = level == .unknown
            ? "暫時確認唔到畫面有冇危險，請先核實周圍環境。"
            : "\(descriptionHK)。請先核實周圍環境，唔好當成行走指示。"
        let messageEN = level == .unknown
            ? "Unable to verify potential hazards. Please check your surroundings."
            : "Possible \(hazard) in the image. Check your surroundings; this is not navigation guidance."

        return VisionAnalysisResult(
            riskLevel: level,
            mainObstacle: LocalizedText(traditionalChinese: descriptionHK,
                                        simplifiedChinese: descriptionCN,
                                        english: descriptionEN),
            direction: "unknown",
            spokenResponse: LocalizedText(traditionalChinese: messageHK,
                                           simplifiedChinese: messageCN,
                                           english: messageEN)
        )
    }

    private static func unknownResult() -> VisionAnalysisResult {
        VisionAnalysisResult(
            riskLevel: .unknown,
            mainObstacle: LocalizedText(
                traditionalChinese: "無法可靠解析本地模型結果",
                simplifiedChinese: "无法可靠解析本地模型结果",
                english: "Unable to parse the on-device model response"),
            direction: "unknown",
            spokenResponse: LocalizedText(
                traditionalChinese: "本地分析結果無法確認，請核實周圍環境。",
                simplifiedChinese: "本地分析结果无法确认，请核实周围环境。",
                english: "The local analysis could not be verified. Please check your surroundings.")
        )
    }

    private static func hazardNames(_ value: String) -> (simplified: String, traditional: String) {
        switch value {
        case "stairs": return ("楼梯", "樓梯")
        case "drop": return ("地面高度变化", "地面高度變化")
        case "vehicle": return ("车辆", "車輛")
        case "obstacle": return ("障碍物", "障礙物")
        default: return ("未知物体", "未知物體")
        }
    }

    private static func locationNames(_ value: String) -> (simplified: String, traditional: String) {
        switch value {
        case "left": return ("左侧", "左側")
        case "center": return ("中央", "中央")
        case "right": return ("右侧", "右側")
        default: return ("中", "中")
        }
    }
}
