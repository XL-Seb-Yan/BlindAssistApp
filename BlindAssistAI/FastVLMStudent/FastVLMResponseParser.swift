import Foundation

/// 本地视觉模型输出的两种状态。
/// 注意：visible 只表示模型描述了某些可见对象，不代表场景安全。
enum FastVLMAnswerKind: Equatable {
    case visible
    case uncertain
}

/// 本地模型经过解析后的结构化结果，避免界面直接依赖自由格式的原始文字。
struct FastVLMAnswer: Equatable {
    let kind: FastVLMAnswerKind
    let description: String

    static func parse(_ raw: String) -> FastVLMAnswer {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = value.uppercased()

        // 生成模型可能偶尔违反提示词，主动给出未经验证的安全路线指示。
        // 这种输出不应该作为可信的物体描述展示，应标记为不确定。
        let prohibitedPhrases = [
            "SAFE TO WALK", "SAFE TO PROCEED", "GO FORWARD",
            "TURN LEFT", "TURN RIGHT", "NO HAZARDS", "NO OBSTACLES"
        ]
        if prohibitedPhrases.contains(where: { upper.contains($0) }) {
            return FastVLMAnswer(kind: .uncertain,
                                 description: "Model gave an unsupported safety claim.")
        }

        // 只接受明确的前缀。模型可能不遵守指令，遇到未知格式时保守处理。
        if upper.hasPrefix("VISIBLE:") {
            let body = String(value.dropFirst("VISIBLE:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                return FastVLMAnswer(kind: .visible, description: body)
            }
        }

        if upper.hasPrefix("UNCERTAIN:") {
            let body = String(value.dropFirst("UNCERTAIN:".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return FastVLMAnswer(
                kind: .uncertain,
                description: body.isEmpty ? "Unable to assess the image reliably." : body
            )
        }

        // 不应将未解析成功或无内容的输出作为可靠的障碍检测。
        return FastVLMAnswer(kind: .uncertain,
                             description: value.isEmpty ? "No reliable description." : value)
    }
}

/// 发送给 FastVLM 的简短指令。较短的输出能降低生成开销，但并不能保证速度或准确率。
enum FastVLMPrompt {
    static let obstacleAwareness = """
    Describe only clearly visible objects and potential obstacles in this image.
    Use one English sentence of at most 20 words.
    If any important part of the scene cannot be assessed, or no obstacle is clear,
    reply UNCERTAIN: followed by a short reason.
    Otherwise reply VISIBLE: followed by the visible objects and their rough image positions.
    Never claim any walking route is safe. Never give left/right/forward walking instructions.
    Do not invent distances, unseen hazards, or objects.
    """
}
