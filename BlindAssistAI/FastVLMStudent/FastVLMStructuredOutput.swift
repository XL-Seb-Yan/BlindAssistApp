import Foundation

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
