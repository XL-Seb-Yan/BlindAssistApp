import CoreImage
import Foundation
import FastVLM
import MLX
import MLXLMCommon
import MLXVLM
import UIKit

/// 对 Apple FastVLM 官方运行模块的轻量封装。
/// 官方模型使用 Core ML 执行视觉编码，并使用 MLX 生成文本；不等于系统自带的 Apple Intelligence。
/// 所有调用由主 actor 协调，避免多个任务同时使用同一份模型上下文。
@MainActor
final class FastVLMEngine {
    private var modelContainer: ModelContainer?
    private var currentlyGenerating = false
    private let parameters = GenerateParameters(temperature: 0.0)
    private let tokenLimit = 72

    init() {
        // Apple 官方 FastVLM 类型需要注册到 MLXVLM 的模型工厂。
        // 必须先安装并链接官方 FastVLM.framework。
        FastVLM.register(modelFactory: VLMModelFactory.shared)
    }

    var loaded: Bool { modelContainer != nil }

    /// 模型只加载一次。首次加载会消耗较多内存和时间，不要每张图片重新创建模型。
    func prepare() async throws {
        guard modelContainer == nil else { return }
        MLX.GPU.set(cacheLimit: 20 * 1024 * 1024)
        // 检查 FastVLM.framework 的实际位置和模型配置文件。
        let frameworkBundle = Bundle(for: FastVLM.self)

        print("[FastVLM] Framework path:")
        print(frameworkBundle.bundleURL.path)

        let configURL = frameworkBundle.url(
            forResource: "config",
            withExtension: "json"
        )

        print("[FastVLM] Config path:")
        print(configURL?.path ?? "CONFIG NOT FOUND")

        guard configURL != nil else {
            throw NSError(
                domain: "BlindAssist.FastVLM",
                code: 1001,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "FastVLM config.json is missing from framework bundle."
                ]
            )
        }

        print("[FastVLM] Starting model container load")

        // config.json、权重和 fastvithd 视觉编码器由官方 FastVLM 框架提供。
        let container = try await VLMModelFactory.shared.loadContainer(
            configuration: FastVLM.modelConfiguration
        ) { progress in
            print("FastVLM load progress: \(Int(progress.fractionCompleted * 100))%")
        }
        modelContainer = container
    }

    /// 运行一次本地场景描述，返回文字以及完整推理耗时。
    /// FastVLM 不是逐帧高 FPS 目标检测器；生成速度须在 iPhone 真机实测。
    func analyze(image: UIImage) async throws -> (text: String, milliseconds: Double) {
        if currentlyGenerating { throw FastVLMEngineError.busy }
        currentlyGenerating = true
        defer { currentlyGenerating = false }

        try await prepare()
        guard let modelContainer else { throw FastVLMEngineError.modelNotLoaded }
        guard let ciImage = CIImage(image: image) else {
            throw FastVLMEngineError.invalidImage
        }

        // 输入包含一张图片和完整的风险描述指令；不传送到互联网。
        let request = UserInput(
            prompt: .text(FastVLMPrompt.obstacleAwareness),
            images: [.ciImage(ciImage)]
        )

        let started = ProcessInfo.processInfo.systemUptime
        let generateParameters = parameters
        let maximumTokens = tokenLimit

        // perform 串行访问模型上下文，避免同时修改同一套推理缓存。
        let result = try await modelContainer.perform { context in
            let input = try await context.processor.prepare(input: request)
            let result = try MLXLMCommon.generate(
                input: input,
                parameters: generateParameters,
                context: context
            ) { tokens in
                if Task.isCancelled || tokens.count >= maximumTokens {
                    return .stop
                }
                return .more
            }
            return result.output
        }
        let duration = (ProcessInfo.processInfo.systemUptime - started) * 1000
        return (result, duration)
    }
}

enum FastVLMEngineError: LocalizedError {
    case busy, invalidImage, modelNotLoaded
    var errorDescription: String? {
        switch self {
        case .busy: return "FastVLM is processing another frame."
        case .invalidImage: return "Cannot read camera image."
        case .modelNotLoaded: return "FastVLM model has not loaded."
        }
    }
}
