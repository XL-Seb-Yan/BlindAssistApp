import Foundation
import UIKit
import CryptoKit

/// 本地 FastVLM 输出小 JSON；在 App 层验证并转换成与豆包相同的 VisionAnalysisResult。
/// 本服务仅依赖已经修好的 FastVLMEngine / Bridge，不直接 import MLX。
@MainActor
final class FastVLMLocalVisionService {
    private let engine = FastVLMEngine()
    #if DEBUG
    private var previousFingerprint: String?
    private var previousOutput: String?
    #endif

    var loaded: Bool { engine.loaded }

    func prepare() async throws {
        try await engine.prepare()
    }

    func analyze(_ image: UIImage) async throws
        -> (result: VisionAnalysisResult, milliseconds: Double) {
        guard loaded else {
            #if DEBUG
            FastVLMDebugLog.shared.event("模型未加载", detail: "请先点击加载 FastVLM 模型")
            #endif
            throw NSError(
                domain: "BlindAssist.FastVLM", code: 2001,
                userInfo: [NSLocalizedDescriptionKey: "Please load FastVLM first."]
            )
        }
        #if DEBUG
            // 计算当前输入图片的指纹，确认每次分析的是不是新画面。
            if let imageData = image.jpegData(compressionQuality: 0.6) {
                let fingerprint = SHA256.hash(data: imageData)
                    .map { String(format: "%02x", $0) }
                    .joined()

                let repeated = previousFingerprint == fingerprint
                previousFingerprint = fingerprint
                FastVLMDebugLog.shared.event(
                    "输入画面",
                    detail: "SHA256=\(fingerprint), repeatedFrame=\(repeated), " +
                            "size=\(Int(image.size.width))x\(Int(image.size.height))"
                )
            }
            #endif
        // 让视觉模型只生成少量 JSON 观察字段。
        #if DEBUG
        FastVLMDebugLog.shared.event("开始 FastVLM 本地推理")
        #endif
        let output: (text: String, milliseconds: Double)
        do {
            output = try await engine.analyze(
                image: image,
                prompt: "Describe the visible objects and their positions in this image in one short sentence."
            )
        } catch {
            #if DEBUG
            FastVLMDebugLog.shared.event("本地推理失败", detail: error.localizedDescription)
            #endif
            throw error
        }
        let observation = FastVLMObservationParser.parse(output.text)
        #if DEBUG
        let repeatedOutput = previousOutput == output.text
        previousOutput = output.text
        FastVLMDebugLog.shared.event("Model response comparison", detail: "repeatedOutput=\(repeatedOutput)")
        FastVLMDebugLog.shared.modelOutput(
            raw: output.text,
            isValidJSON: observation != nil,
            hazard: observation?.hazard,
            position: observation?.position,
            uncertain: observation?.uncertain,
            milliseconds: output.milliseconds
        )
        #endif

        // JSON 不合法时，保守返回 unknown，不虚构风险等级或行走路线。
        // 可以在调试时通过下方日志查看是否解析成功，但不打印原始图像或场景文字。
        #if DEBUG
        print("[FastVLMJSON] valid=\(observation != nil), latencyMs=\(Int(output.milliseconds))")
        #endif

        let rawCheck = FastVLMCoarseLocalizer().observe(output.text)
        let scene = rawCheck.sceneDescription.isEmpty ? "" : (observation?.scene ?? output.text)
        let spatial = FastVLMCoarseLocalizer().observe(scene)
        let assessment = SpatialRiskAssessmentEngine().assess(spatial)
        let feedback = SpatialFeedbackGenerator().make(spatial, assessment: assessment)
        let description = spatial.sceneDescription.isEmpty ? "Unable to assess the image." : spatial.sceneDescription
        var result = VisionAnalysisResult(riskLevel: assessment.level,
            mainObstacle: LocalizedText(chinese: description, english: description),
            direction: "unknown", spokenResponse: feedback)
        result.spatialObservation = spatial
        #if DEBUG
        FastVLMDebugLog.shared.event("Spatial assessment", detail: "scene=\(description), objects=\(spatial.obstacles.map { "\($0.category.rawValue):\($0.imagePosition.rawValue)" }.joined(separator: ",")), risk=\(assessment.level.rawValue), evidence=\(assessment.evidence), feedback=\(feedback.english)")
        #endif
        #if DEBUG
        FastVLMDebugLog.shared.event(
            "已生成首页结果",
            detail: "riskLevel=\(result.riskLevel.rawValue), direction=\(result.direction)"
        )
        #endif
        return (result: result, milliseconds: output.milliseconds)
    }
}
