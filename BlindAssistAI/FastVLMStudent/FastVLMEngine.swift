import Foundation
import FastVLM
import UIKit

/// BlindAssist App-side facade for the FastVLM framework bridge.
/// The app does NOT directly import MLX / MLXLMCommon / MLXVLM.
/// All model initialization and inference happens inside FastVLM.framework.
@MainActor
final class FastVLMEngine {
    private static var isAnalyzing = false
    private let bridge = BlindAssistFastVLMBridge()

    var loaded: Bool { bridge.loaded }

    func prepare() async throws {
        try await bridge.prepare()
    }

    // 可选传入短 JSON 提示词；实验页面保留原有场景描述提示词。
    func analyze(image: UIImage,
                 prompt: String = FastVLMPrompt.obstacleAwareness) async throws
        -> (text: String, milliseconds: Double) {
        guard !Self.isAnalyzing else {
            throw NSError(domain: "BlindAssist.FastVLM", code: 2002,
                          userInfo: [NSLocalizedDescriptionKey: "The previous analysis is still finishing. Please try again."])
        }
        Self.isAnalyzing = true
        defer { Self.isAnalyzing = false }
        try Task.checkCancellation()
        return try await bridge.analyze(image: image, prompt: prompt)
    }
}
