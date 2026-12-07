import Foundation
import UIKit

/// 本地 FastVLM 输出小 JSON；在 App 层验证并转换成与豆包相同的 VisionAnalysisResult。
/// 本服务仅依赖已经修好的 FastVLMEngine / Bridge，不直接 import MLX。
@MainActor
final class FastVLMLocalVisionService {
    private let engine = FastVLMEngine()

    var loaded: Bool { engine.loaded }

    func prepare() async throws {
        try await engine.prepare()
    }

    func analyze(_ image: UIImage) async throws
        -> (result: VisionAnalysisResult, milliseconds: Double) {
        guard loaded else {
            throw NSError(
                domain: "BlindAssist.FastVLM", code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "Please load FastVLM first."]
            )
        }

        // 让视觉模型只生成少量 JSON 观察字段。
        let output = try await engine.analyze(
            image: image,
            prompt: FastVLMJSONPrompt.observation
        )
        let observation = FastVLMObservationParser.parse(output.text)

        // JSON 不合法时，保守返回 unknown，不虚构风险等级或行走路线。
        // 可以在调试时通过下方日志查看是否解析成功，但不打印原始图像或场景文字。
        #if DEBUG
        print("[FastVLMJSON] valid=\(observation != nil), latencyMs=\(Int(output.milliseconds))")
        #endif

        let result = FastVLMRiskAdapter.convert(observation)
        return (result: result, milliseconds: output.milliseconds)
    }
}
