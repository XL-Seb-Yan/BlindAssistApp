import Foundation
import UIKit
import CryptoKit

/// Convert a FastVLM scene description to the same result type used by cloud analysis.
/// 本服务仅依赖已经修好的 FastVLMEngine / Bridge，不直接 import MLX。
@MainActor
final class FastVLMLocalVisionService {
    private let engine = FastVLMEngine()
    #if DEBUG
    private var frameNumber = 0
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
        try Task.checkCancellation()
        #if DEBUG
            frameNumber += 1
            FastVLMDebugLog.shared.event("Inference frame", detail: "number=\(frameNumber)")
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
        try Task.checkCancellation()
        #if DEBUG
        let processingStart = ProcessInfo.processInfo.systemUptime
        #endif
        let spatial = FastVLMSceneProcessor.process(output.text)
        let assessment = SpatialRiskAssessmentEngine().assess(spatial)
        let feedback = SpatialFeedbackGenerator().make(spatial, assessment: assessment)
        let description = spatial.sceneDescription
        var result = VisionAnalysisResult(riskLevel: assessment.level,
            mainObstacle: LocalizedText(traditionalChinese: "模型英文原文：" + description,
                                        simplifiedChinese: "模型英文原文：" + description,
                                        english: description.isEmpty ? "No usable scene description" : description),
            direction: "unknown", spokenResponse: feedback)
        result.spatialObservation = spatial
        #if DEBUG
        let repeatedOutput = previousOutput == output.text
        previousOutput = output.text
        FastVLMDebugLog.shared.modelOutput(raw: output.text, usable: spatial.hasUsableDescription,
                                          milliseconds: output.milliseconds)
        FastVLMDebugLog.shared.event("Spatial assessment", detail: "source=FastVLM, positionEvidence=textOnly, processingMs=\((ProcessInfo.processInfo.systemUptime - processingStart) * 1000), repeatedOutput=\(repeatedOutput), objects=\(spatial.obstacles.map { "\($0.category.rawValue):\($0.imagePosition.rawValue):uncertain=\($0.identificationUncertain)" }.joined(separator: ",")), observationUncertain=\(spatial.isUncertain), risk=\(assessment.level.rawValue), evidence=\(assessment.evidence), action=\(assessment.action.rawValue), speechEN=\(feedback.english), speechCN=\(feedback.simplifiedChinese), speechHK=\(feedback.traditionalChinese)")
        #endif
        return (result: result, milliseconds: output.milliseconds)
    }
}
