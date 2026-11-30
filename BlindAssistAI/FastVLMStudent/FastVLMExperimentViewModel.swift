import Combine
import Foundation
import UIKit

/// 独立的实验 ViewModel：不改变原有单次拍照或豆包连续模式。
/// 主要负责：摄像头 -> FastVLM -> 可选豆包补充 -> UI。
@MainActor
final class FastVLMExperimentViewModel: ObservableObject {
    @Published var running = false
    @Published var isLoadingModel = false
    @Published var localStatus = "FastVLM is not loaded"
    @Published var localText = ""
    @Published var localLatencyMs: Double = 0
    @Published var localCount = 0
    @Published var cloudStatus = "Cloud fallback disabled"
    @Published var cloudText = ""
    @Published var allowCloudFallback = false

    let camera = LiveCameraManager()
    private let engine = FastVLMEngine()
    private let cloud = OpenAIVisionAnalyzer()
    private let policy = FastVLMCloudPolicy.classroom

    private var localTask: Task<Void, Never>?
    private var cloudTask: Task<Void, Never>?
    private var nextFrameTask: Task<Void, Never>?
    private var runID = 0
    private var uncertainCount = 0
    private var cloudCount = 0
    private var lastCloudRequest = Date.distantPast
    private var cloudInFlight = false
    private var latestSnapshot: UIImage?

    /// 首次展示页面时在后台准备模型。只在模型可用后允许开始实验。
    func prepareModel() async {
        guard !engine.loaded, !isLoadingModel else { return }
        isLoadingModel = true
        localStatus = "Loading FastVLM 0.5B..."
        do {
            try await engine.prepare()
            localStatus = "Model loaded; ready to start"
        } catch {
            localStatus = "Model loading failed: \(error.localizedDescription)"
            print("FastVLM load error:", error)
        }
        isLoadingModel = false
    }

    func start() {
        guard !running, engine.loaded else {
            if !engine.loaded { localStatus = "Load the model before starting" }
            return
        }
        runID += 1
        uncertainCount = 0
        cloudCount = 0
        lastCloudRequest = Date()  // 课堂开始后先观察一段时间，避免第一帧立即调用云端。
        latestSnapshot = nil
        localCount = 0
        cloudText = ""
        running = true
        localStatus = "Waiting for a camera frame..."
        cloudStatus = allowCloudFallback ? "Cloud standby" : "Cloud fallback disabled"

        camera.onFrame = { [weak self] image in
            self?.process(image)
        }
        camera.onError = { [weak self] message in
            self?.stop()
            self?.localStatus = message
        }
        camera.start()
        camera.requestNextFrame()
    }

    func stop() {
        guard running else { return }
        runID += 1
        running = false
        localTask?.cancel()
        cloudTask?.cancel()
        nextFrameTask?.cancel()
        localTask = nil
        cloudTask = nil
        nextFrameTask = nil
        cloudInFlight = false
        camera.stop()
        camera.onFrame = nil
        camera.onError = nil
        localStatus = "Stopped"
    }

    /// 处理相机送来的一帧。只有上一帧完成之后才会再向相机请求一帧。
    /// 这种方式避免对生成式 VLM 进行错误的高 FPS 并发调用。
    private func process(_ image: UIImage) {
        guard running, localTask == nil else { return }
        let thisRun = runID
        latestSnapshot = image
        localStatus = "FastVLM analyzing locally..."

        localTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                // 被取消或停止时，本轮的清理不能启动下一次识别。
                if self.runID == thisRun && self.running {
                    self.localTask = nil
                    self.scheduleNextFrame(for: thisRun)
                }
            }

            do {
                let result = try await self.engine.analyze(image: image)
                guard self.running, self.runID == thisRun, !Task.isCancelled else { return }
                let answer = FastVLMAnswer.parse(result.text)
                self.localLatencyMs = result.milliseconds
                self.localText = answer.description
                self.localStatus = answer.kind == .visible
                    ? "Visible objects described (not safety verified)"
                    : "Uncertain: additional analysis may help"
                self.localCount += 1
                self.uncertainCount = answer.kind == .uncertain ? self.uncertainCount + 1 : 0
                self.maybeRequestCloud(image: image, manual: false, run: thisRun)
            } catch {
                guard self.running, self.runID == thisRun, !Task.isCancelled else { return }
                self.uncertainCount += 1
                self.localStatus = "Local inference failed: \(error.localizedDescription)"
                self.localText = "Unable to verify the camera scene."
                self.maybeRequestCloud(image: image, manual: false, run: thisRun)
            }
        }
    }

    /// 用户点击按钮可主动请求豆包；同样受到频率和次数限制。
    func requestCloudManually() {
        guard running, let image = latestSnapshot else { return }
        maybeRequestCloud(image: image, manual: true, run: runID)
    }

    private func maybeRequestCloud(image: UIImage, manual: Bool, run: Int) {
        guard allowCloudFallback, running, runID == run else { return }
        let elapsed = Date().timeIntervalSince(lastCloudRequest)
        guard policy.shouldRequestCloud(
            uncertainCount: uncertainCount,
            secondsSinceLastRequest: elapsed,
            requestCount: cloudCount,
            inFlight: cloudInFlight,
            requestedByUser: manual
        ) else { return }

        cloudCount += 1
        cloudInFlight = true
        lastCloudRequest = Date()
        let snapshotTime = Date()
        cloudStatus = "Doubao analyzing a saved frame..."

        // 云端任务独立运行：本地识别无需等待它完成。
        cloudTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.runID == run {
                    self.cloudInFlight = false
                    self.cloudTask = nil
                }
            }
            do {
                let result = try await self.cloud.analyzeImage(image)
                guard self.running, self.runID == run, !Task.isCancelled else { return }
                let age = Date().timeIntervalSince(snapshotTime)
                self.cloudText = result.mainObstacle.simplifiedChinese
                self.cloudStatus = String(format: "Doubao snapshot from %.1fs ago — not live guidance", age)
                // 不把旧云端分析当作实时结果覆盖本地画面。
            } catch {
                guard self.running, self.runID == run, !Task.isCancelled else { return }
                self.cloudStatus = "Doubao unavailable: \(error.localizedDescription)"
            }
        }
    }

    private func scheduleNextFrame(for run: Int) {
        nextFrameTask?.cancel()
        nextFrameTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
            guard let self, self.running, self.runID == run, !Task.isCancelled else { return }
            self.camera.requestNextFrame()
        }
    }
}
