// BlindAssist FastVLM integration bridge.
// The MLX model must be initialized, evaluated, and generated inside the
// same binary to avoid duplicated SwiftPM runtime model/protocol identities.
// Keep this file in the official FastVLM FRAMEWORK target (not App target).

import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXVLM
import UIKit

@MainActor
public final class BlindAssistFastVLMBridge {
    private var container: ModelContainer?
    private var isGenerating = false
    private let parameters = GenerateParameters(temperature: 0.0)
    private let maximumTokens = 72

    public init() {
        FastVLM.register(modelFactory: VLMModelFactory.shared)
    }

    public var loaded: Bool { container != nil }

    public func prepare() async throws {
        if container != nil { return }
        MLX.GPU.set(cacheLimit: 20 * 1024 * 1024)
        print("[BlindAssistBridge] Starting model load inside FastVLM.framework")
        let loadedContainer = try await VLMModelFactory.shared.loadContainer(
            configuration: FastVLM.modelConfiguration
        ) { progress in
            print("[BlindAssistBridge] Model load: \(Int(progress.fractionCompleted * 100))%")
        }
        container = loadedContainer
        print("[BlindAssistBridge] Model ready")
    }

    public func analyze(image: UIImage, prompt: String) async throws ->
        (text: String, milliseconds: Double)
    {
        if isGenerating {
            throw NSError(domain: "BlindAssist.FastVLM", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Model is busy"])
        }
        isGenerating = true
        defer { isGenerating = false }

        try await prepare()
        guard let container = container else {
            throw NSError(domain: "BlindAssist.FastVLM", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Model not loaded"])
        }
        guard let ciImage = CIImage(image: image) else {
            throw NSError(domain: "BlindAssist.FastVLM", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid image"])
        }

        let input = UserInput(prompt: .text(prompt), images: [.ciImage(ciImage)])
        let parameters = self.parameters
        let maximumTokens = self.maximumTokens
        let started = ProcessInfo.processInfo.systemUptime

        let output = try await container.perform { context in
            let prepared = try await context.processor.prepare(input: input)
            let result = try MLXLMCommon.generate(
                input: prepared, parameters: parameters, context: context
            ) { tokens in
                if Task.isCancelled || tokens.count >= maximumTokens {
                    return .stop
                }
                return .more
            }
            return result.output
        }
        let duration = (ProcessInfo.processInfo.systemUptime - started) * 1000
        return (text: output, milliseconds: duration)
    }
}
