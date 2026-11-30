import Foundation
import FastVLM
import UIKit

/// BlindAssist App-side facade for the FastVLM framework bridge.
/// The app does NOT directly import MLX / MLXLMCommon / MLXVLM.
/// All model initialization and inference happens inside FastVLM.framework.
@MainActor
final class FastVLMEngine {
    private let bridge = BlindAssistFastVLMBridge()

    var loaded: Bool { bridge.loaded }

    func prepare() async throws {
        try await bridge.prepare()
    }

    func analyze(image: UIImage) async throws -> (text: String, milliseconds: Double) {
        try await bridge.analyze(
            image: image,
            prompt: FastVLMPrompt.obstacleAwareness
        )
    }
}
