import Foundation
import UIKit

/// 把本地生成式视觉模型接入原有的 VisionAnalysisResult 数据结构。
/// 注意：FastVLM 是场景描述模型，不是经过验证的危险程度分类器。
/// 因此本地模式一律使用 unknown 风险等级，不产生行走方向指示。
@MainActor
final class FastVLMLocalVisionService {
    private let engine = FastVLMEngine()

    var loaded: Bool { engine.loaded }

    /// 只有用户点击“加载本地模型”时才触发，避免打开首页就立即初始化模型。
    func prepare() async throws {
        try await engine.prepare()
    }

    /// 所有推理留在官方 FastVLM.framework 中的 Bridge 内部执行。
    /// 此类不导入 MLX / MLXVLM，从而保留上次修复的运行时链接边界。
    func analyze(_ image: UIImage) async throws
        -> (result: VisionAnalysisResult, milliseconds: Double) {
        guard loaded else {
            throw NSError(
                domain: "BlindAssist.FastVLM",
                code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "Please load FastVLM first."]
            )
        }

        let output = try await engine.analyze(image: image)
        let answer = FastVLMAnswer.parse(output.text)
        let description = answer.description

        // 原有 FastVLM Prompt 要求英文输出，暂时保留原文，避免伪翻译。
        // 语音播放时可使用 en-US；中文模型提示可在下个实验阶段测试。
        let readable = LocalizedText(
            traditionalChinese: description,
            simplifiedChinese: description,
            english: description
        )

        let result = VisionAnalysisResult(
            riskLevel: .unknown,
            mainObstacle: readable,
            direction: "unknown",
            spokenResponse: readable
        )
        return (result: result, milliseconds: output.milliseconds)
    }
}
