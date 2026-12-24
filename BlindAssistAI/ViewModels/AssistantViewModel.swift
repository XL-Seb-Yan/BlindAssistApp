import Combine
import Foundation
import SwiftUI
import UIKit
@MainActor
final class AssistantViewModel: ObservableObject {
  @Published var language: AppLanguage = .simplifiedChinese

  // 当前识别模式：默认云端，保留以前课堂已经跑通的功能。
  @Published var recognitionMode: RecognitionMode = .doubao
  @Published var fastVLMIsLoading = false
  @Published var fastVLMIsReady = false
  @Published var fastVLMStatus = "本地模型尚未加载"
  @Published var lastLocalLatencyMs: Double = 0

  // 复用一份 FastVLM 模型对象，不要每帧重复初始化。
  private let localVision = FastVLMLocalVisionService()
  @Published var status: AssistantStatus = .idle
    @Published var isContinuousMode = false
    @Published var continuousAnalysisCount = 0

    let liveCamera = LiveCameraManager()
    private var liveAnalysisTask: Task<Void, Never>?
    private var nextFrameTask: Task<Void, Never>?
    private var liveRun = RecognitionRun()
    private var stillTask: Task<Void, Never>?
    private var stillRunID = 0
    private var lastSpokenSignature: String?
    private var lastSpokenAt = Date.distantPast
    private let maxAnalysesPerSession = 24

  @Published var latestResult = VisionAnalysisResult(
    riskLevel: .unknown,
    mainObstacle: LocalizedText(
      traditionalChinese: "尚未開始識別",
      simplifiedChinese: "尚未开始识别",
      english: "Scanning has not started"
    ),
    direction: "unknown",
    spokenResponse: LocalizedText(
      traditionalChinese: "歡迎使用助盲環境感知助手。請點擊拍照分析。",
      simplifiedChinese: "欢迎使用助盲环境感知助手。请点击拍照分析。",
      english: "Welcome to BlindAssist AI. Tap scan to analyze your surroundings."
    )
  )

  @Published var capturedImage: UIImage?
  @Published var showCamera = false
  @Published var showAlert = false
  @Published var alertMessage = ""

  private let speechManager = SpeechManager()
  private let hapticManager = HapticManager()
  private let analyzer:VisionAnalyzing
  init(analyzer:VisionAnalyzing = OpenAIVisionAnalyzer()){
    self.analyzer = analyzer
  }

  func toggleLanguage() {
    language = language.next
    speechManager.speak(text.languageChanged, language: language.speechCode)
  }

    /// 切换识别引擎时停止当前循环，保证不会把旧帧结果混入新模式。
    func selectRecognitionMode(_ mode: RecognitionMode) {
        guard recognitionMode != mode else { return }
        stopContinuousMode()
        invalidateStillAnalysis()
        speechManager.stop()
        recognitionMode = mode
        #if DEBUG
        FastVLMDebugLog.shared.event("模式切换", detail: "\(mode.rawValue)")
        #endif
        capturedImage = nil
        lastLocalLatencyMs = 0
        status = .idle
        // 重置结果，避免切到本地时仍显示上一次云端给出的风险/方向。
        latestResult = VisionAnalysisResult(
            riskLevel: .unknown,
            mainObstacle: LocalizedText(chinese: "尚未开始识别", english: "Not scanned yet"),
            direction: "unknown",
            spokenResponse: LocalizedText(chinese: "请选择识别并开始分析", english: "Select a mode and start scanning")
        )
    }

    /// 加载操作由按钮触发，不能在首页 .onAppear 自动调用。
    func loadFastVLM() {
        guard !fastVLMIsLoading, !fastVLMIsReady else { return }
        fastVLMIsLoading = true
        fastVLMStatus = "正在加载 FastVLM 0.5B..."
        #if DEBUG
        FastVLMDebugLog.shared.event("开始加载 FastVLM 模型")
        #endif
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.fastVLMIsLoading = false }
            do {
                try await self.localVision.prepare()
                self.fastVLMIsReady = self.localVision.loaded
                self.fastVLMStatus = self.fastVLMIsReady ? "FastVLM 已加载，可以识别" : "模型未能加载"
                #if DEBUG
                FastVLMDebugLog.shared.event("模型加载结束", detail: self.fastVLMStatus)
                #endif
            } catch {
                self.fastVLMStatus = "加载失败：\(error.localizedDescription)"
                #if DEBUG
                FastVLMDebugLog.shared.event("模型加载失败", detail: error.localizedDescription)
                #endif
            }
        }
    }

    /// 云端、本地共同返回原有 VisionAnalysisResult，不改现有 UI 数据结构。
    private func analyzeWithSelectedMode(_ image: UIImage, mode: RecognitionMode)
        async throws -> VisionAnalysisResult {
        switch mode {
        case .doubao:
            #if DEBUG
            FastVLMDebugLog.shared.event("豆包云端请求开始")
            #endif
            do {
                let cloudResult = try await analyzer.analyzeImage(image)
                #if DEBUG
                FastVLMDebugLog.shared.event("豆包云端返回", detail: "risk=\(cloudResult.riskLevel.rawValue)")
                #endif
                // The cloud's free-form speech and direction are unverified navigation advice.
                let observation = FastVLMCoarseLocalizer(source: .doubao).observe(cloudResult.mainObstacle.english)
                let assessment = SpatialRiskAssessmentEngine().assess(observation)
                return VisionAnalysisResult(riskLevel: assessment.level, mainObstacle: cloudResult.mainObstacle,
                    direction: "unknown", spokenResponse: SpatialFeedbackGenerator().make(observation, assessment: assessment),
                    spatialObservation: observation)
            } catch {
                #if DEBUG
                FastVLMDebugLog.shared.event("豆包云端失败", detail: error.localizedDescription)
                #endif
                throw error
            }
        case .fastVLM:
            let output = try await localVision.analyze(image)
            try Task.checkCancellation()
            lastLocalLatencyMs = output.milliseconds
            return output.result
        }
    }

    private func presentFeedback(_ result: VisionAnalysisResult, mode: RecognitionMode) {
        if result.riskLevel == .medium { hapticManager.lightTap() }
        let message = result.spokenResponse.value(for: language)
        #if DEBUG
        FastVLMDebugLog.shared.event("TTS", detail: "\(mode.rawValue) | \(language.speechCode) | \(message)")
        #endif
        speechManager.speak(message, language: language.speechCode)
    }

    func openCamera() {
        invalidateStillAnalysis()
        if isContinuousMode { stopContinuousMode() }
        status = .ready

        // Simulator: use a test image
        #if targetEnvironment(simulator)

        print("Running in Simulator")

        guard let image = UIImage(named: "TestScene") else {
            print("TestScene image not found")
            return
        }

        print("Test image loaded")

        handleCapturedImage(image)
        return

        #else

        // Real iPhone: use camera
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            alertMessage = text.cameraUnavailableAlert
            showAlert = true

            speechManager.speak(
                text.cameraUnavailableSpeech,
                language: language.speechCode
            )
            return
        }

        speechManager.speak(
            text.cameraPrompt,
            language: language.speechCode
        )

        showCamera = true

        #endif
    }


  func handleCapturedImage(_ image: UIImage) {
    capturedImage = image
    #if DEBUG
    FastVLMDebugLog.shared.event("收到拍照画面", detail: "\(image.size.width) × \(image.size.height) 像素")
    #endif
    analyzeCapturedImage()
  }

    func analyzeCapturedImage() {
        guard let image = capturedImage else {
            return
        }

        let selectedMode = recognitionMode
        if selectedMode == .fastVLM && !fastVLMIsReady {
            alertMessage = "请先点击‘加载本地模型’，待加载完成后再拍照。"
            showAlert = true
            return
        }

        invalidateStillAnalysis()
        let requestID = stillRunID
        status = .analyzing

        speechManager.speak(
            text.analyzingSpeech,
            language: language.speechCode
        )

        stillTask = Task { @MainActor in
            do {
                let result = try await analyzeWithSelectedMode(image, mode: selectedMode)
                guard recognitionMode == selectedMode, stillRunID == requestID, !Task.isCancelled else { return }

                latestResult = result
                status = .completed

                presentFeedback(result, mode: selectedMode)

            } catch {
                #if DEBUG
                FastVLMDebugLog.shared.event("拍照分析报错", detail: error.localizedDescription)
                #endif
                guard recognitionMode == selectedMode, stillRunID == requestID, !Task.isCancelled else { return }
                latestResult = VisionAnalysisResult(
                    riskLevel: .unknown,
                    mainObstacle: LocalizedText(
                        traditionalChinese: "暫時無法完成分析",
                        simplifiedChinese: "暂时无法完成分析",
                        english: "Analysis could not be completed"
                    ),
                    direction: "unknown",
                    spokenResponse: LocalizedText(
                        traditionalChinese: "暫時分析唔到，停低先，再試多次。",
                        simplifiedChinese: "暂时无法完成分析，请停下并重新尝试。",
                        english: "Analysis failed. Please stop and try again."
                    )
                )

                status = .completed
                handleResultFeedback(latestResult)
            }
        }
    }

    func startContinuousMode() {
        guard !isContinuousMode else { return }
        if recognitionMode == .fastVLM && !fastVLMIsReady {
            alertMessage = "请先加载 FastVLM 模型，再开始连续识别。"
            showAlert = true
            return
        }

        invalidateStillAnalysis()
        liveRun.invalidate()
        isContinuousMode = true
        #if DEBUG
        FastVLMDebugLog.shared.event("开始连续识别", detail: recognitionMode.rawValue)
        #endif
        continuousAnalysisCount = 0
        lastSpokenSignature = nil
        lastSpokenAt = .distantPast
        status = .ready

        liveCamera.onFrame = { [weak self] image in
            self?.analyzeLiveFrame(image)
        }
        liveCamera.onError = { [weak self] message in
            self?.stopContinuousMode()
            self?.alertMessage = message
            self?.showAlert = true
        }

        liveCamera.start()
        liveCamera.requestNextFrame()
    }

    func stopContinuousMode() {
        guard isContinuousMode else { return }

        liveRun.invalidate()  // Invalidate any earlier response.
        isContinuousMode = false
        nextFrameTask?.cancel()
        nextFrameTask = nil
        liveAnalysisTask?.cancel()
        liveAnalysisTask = nil

        liveCamera.stop()
        liveCamera.onFrame = nil
        liveCamera.onError = nil
        speechManager.stop()
        status = .paused
    }

    private func analyzeLiveFrame(_ image: UIImage) {
        guard isContinuousMode, liveAnalysisTask == nil else { return }

        let currentRun = liveRun.token
        let selectedMode = recognitionMode
        capturedImage = image
        status = .analyzing
        continuousAnalysisCount += 1
        #if DEBUG
        FastVLMDebugLog.shared.event("Frame", detail: "number=\(continuousAnalysisCount), source=\(selectedMode.rawValue)")
        #endif

        liveAnalysisTask = Task { @MainActor [weak self] in
            guard let self else { return }

            do {
                let result = try await self.analyzeWithSelectedMode(image, mode: selectedMode)
                guard self.isContinuousMode,
                      self.liveRun.accepts(currentRun),
                      !Task.isCancelled else { return }

                let riskChanged = result.riskLevel != self.latestResult.riskLevel
                self.latestResult = result
                self.status = .completed

                let signature: String
                if let spatial = result.spatialObservation {
                    signature = spatial.obstacles.map { "\($0.category.rawValue):\($0.imagePosition.rawValue):\($0.identificationUncertain)" }.sorted().joined(separator: "|") + "|" + self.language.speechCode + "|" + result.riskLevel.rawValue + "|" + SpatialRiskAssessmentEngine().assess(spatial).action.rawValue
                } else {
                    signature = "\(result.riskLevel.rawValue)|\(result.mainObstacle.value(for: self.language))"
                }
                let enoughTimePassed = Date().timeIntervalSince(self.lastSpokenAt) >= 10
                if signature != self.lastSpokenSignature && (riskChanged || enoughTimePassed) {
                    self.lastSpokenSignature = signature
                    self.lastSpokenAt = Date()
                    self.presentFeedback(result, mode: selectedMode)
                }

            } catch {
                guard self.isContinuousMode,
                      self.liveRun.accepts(currentRun),
                      !Task.isCancelled else { return }

                print("[表情] Continuous analysis failed:", error)
                #if DEBUG
                FastVLMDebugLog.shared.event("连续分析报错", detail: error.localizedDescription)
                #endif
                self.status = .failed
                self.latestResult = VisionAnalysisResult(
                    riskLevel: .unknown,
                    mainObstacle: LocalizedText(
                        traditionalChinese: "暫時無法確認前方環境",
                        simplifiedChinese: "暂时无法确认前方环境",
                        english: "Unable to verify the scene"
                    ),
                    direction: "unknown",
                    spokenResponse: LocalizedText(
                        traditionalChinese: "暫時分析唔到，請停低。",
                        simplifiedChinese: "暂时无法分析，请先停下。",
                        english: "Analysis unavailable. Please stop."
                    )
                )

                if self.lastSpokenSignature != "network-error" {
                    self.lastSpokenSignature = "network-error"
                    self.lastSpokenAt = Date()
                    self.handleResultFeedback(self.latestResult)
                }
            }

            guard self.isContinuousMode,
                  self.liveRun.accepts(currentRun),
                  !Task.isCancelled else { return }

            self.liveAnalysisTask = nil
            if self.continuousAnalysisCount >= self.maxAnalysesPerSession {
                self.stopContinuousMode()
                self.alertMessage = selectedMode == .fastVLM
                    ? "本轮已进行 24 次本地分析。为控制设备负载，请手动重新开始。"
                    : "本轮已进行 24 次云端分析。为控制费用，请手动重新开始。"
                self.showAlert = true
            } else {
                self.scheduleNextFrame(run: currentRun)
            }
        }
    }

    private func scheduleNextFrame(run: Int) {
        nextFrameTask?.cancel()
        nextFrameTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 5_000_000_000)
            } catch {
                return
            }

            guard let self,
                  self.isContinuousMode,
                  self.liveRun.accepts(run),
                  !Task.isCancelled else { return }

            self.liveCamera.requestNextFrame()
        }
    }


  func simulateHighRisk() {
    invalidateStillAnalysis()
    if isContinuousMode { stopContinuousMode() }
    let mockAnalyzer = MockVisionAnalyzer()
    let result = mockAnalyzer.highRiskScene()
    
    latestResult = result
    status = .completed
    handleResultFeedback(result)
  }

  private func invalidateStillAnalysis() {
    stillRunID += 1
    stillTask?.cancel()
    stillTask = nil
  }

  func pause() {
    invalidateStillAnalysis()
      if isContinuousMode { stopContinuousMode() }
    status = .paused
    hapticManager.lightTap()
    speechManager.speak(text.pausedSpeech, language: language.speechCode)
  }

  func emergencyHelp() {
    hapticManager.error()
    speechManager.speak(text.emergencyHelpSpeech, language: language.speechCode)
  }

  private func handleResultFeedback(_ result: VisionAnalysisResult) {
    switch result.riskLevel {
    case .low:
      hapticManager.lightTap()
    case .medium:
      hapticManager.warning()
    case .high:
      hapticManager.error()
    case .unknown:
      hapticManager.warning()
    }

    speechManager.speak(result.spokenResponse.value(for: language), language: language.speechCode)
  }

  func directionText(_ direction: String) -> String {
    switch (direction, language) {
    case ("left", .traditionalChinese):
      return "向左繞行"
    case ("left", .simplifiedChinese):
      return "向左绕行"
    case ("left", .english):
      return "Move left"
    case ("right", .traditionalChinese):
      return "向右繞行"
    case ("right", .simplifiedChinese):
      return "向右绕行"
    case ("right", .english):
      return "Move right"
    case ("forward", .traditionalChinese):
      return "謹慎直行"
    case ("forward", .simplifiedChinese):
      return "谨慎直行"
    case ("forward", .english):
      return "Continue carefully"
    case ("stop", .traditionalChinese):
      return "立即停下"
    case ("stop", .simplifiedChinese):
      return "立即停下"
    case ("stop", .english):
      return "Stop immediately"
    case ("slow", .traditionalChinese):
      return "放慢速度"
    case ("slow", .simplifiedChinese):
      return "放慢速度"
    case ("slow", .english):
      return "Slow down"
    case (_, .traditionalChinese):
      return "無法判斷"
    case (_, .simplifiedChinese):
      return "无法判断"
    case (_, .english):
      return "Unknown"
    }
  }

  var statusText: String {
    status.displayText(for: language)
  }

  var spokenResponseText: String {
    latestResult.spokenResponse.value(for: language)
  }

  var mainObstacleText: String {
    latestResult.mainObstacle.value(for: language)
  }

  var riskLevelText: String {
    latestResult.riskLevel.displayText(for: language)
  }

  var text: AppText {
    AppText(language: language)
  }

  var statusColor: Color {
    switch status {
    case .idle:
      return .gray
    case .ready:
      return .blue
    case .analyzing:
      return .orange
    case .completed:
      return .green
    case .paused:
      return .yellow
    case .failed:
        return .red
    }
  }

  var resultBackgroundColor: Color {
    switch latestResult.riskLevel {
    case .low:
      return Color.green.opacity(0.22)
    case .medium:
      return Color.orange.opacity(0.25)
    case .high:
      return Color.red.opacity(0.28)
    case .unknown:
      return Color.gray.opacity(0.22)
    }
  }
}

struct AppText {
  let language: AppLanguage

  var alertTitle: String {
    switch language {
    case .traditionalChinese:
      return "提示"
    case .simplifiedChinese:
      return "提示"
    case .english:
      return "Notice"
    }
  }

  var languageChanged: String {
    switch language {
    case .traditionalChinese:
      return "已經轉為廣東話啦。"
    case .simplifiedChinese:
      return "已切换为简体中文。"
    case .english:
      return "Language switched to English."
    }
  }

  var headerTitle: String {
    switch language {
    case .traditionalChinese:
      return "助盲環境感知助手"
    case .simplifiedChinese:
      return "助盲环境感知助手"
    case .english:
      return "Blind Environment Assistant"
    }
  }

  var headerSubtitle: String {
    localized(
      traditional: "拍攝前方環境，並用 AI 模擬分析障礙物與風險。",
      simplified: "拍摄前方环境，并用 AI 模拟分析障碍物与风险。",
      english: "Capture the area ahead and simulate AI analysis of obstacles and risk."
    )
  }

  var headerAccessibilityLabel: String {
    localized(
      traditional: "助盲環境感知助手，拍攝前方環境，並用人工智能模擬分析障礙物與風險。",
      simplified: "助盲环境感知助手，拍摄前方环境，并用人工智能模拟分析障碍物与风险。",
      english: "Blind environment assistant. Capture the area ahead and simulate artificial intelligence analysis of obstacles and risk."
    )
  }

  var cameraSectionTitle: String {
    localized(traditional: "目前拍攝畫面", simplified: "当前拍摄画面", english: "Current Photo")
  }

  var noPhotoText: String {
    localized(traditional: "尚未拍攝照片", simplified: "尚未拍摄照片", english: "No photo yet")
  }

  var photoCapturedAccessibilityLabel: String {
    localized(traditional: "已經拍攝一張照片", simplified: "已经拍摄一张照片", english: "One photo has been captured")
  }

  var currentStatusTitle: String {
    localized(traditional: "目前狀態", simplified: "当前状态", english: "Current Status")
  }

  var aiTipTitle: String {
    localized(traditional: "AI 提示", simplified: "AI 提示", english: "AI Guidance")
  }

  var riskLevelTitle: String {
    localized(traditional: "風險等級", simplified: "风险等级", english: "Risk Level")
  }

  var mainSituationTitle: String {
    localized(traditional: "主要情況", simplified: "主要情况", english: "Main Situation")
  }

  var suggestedDirectionTitle: String {
    localized(traditional: "建議方向", simplified: "建议方向", english: "Suggested Direction")
  }

  var scanButtonTitle: String {
    localized(traditional: "拍照分析", simplified: "拍照分析", english: "Scan")
  }

  var scanButtonAccessibility: String {
    localized(
      traditional: "打開攝像頭，拍攝前方環境並分析",
      simplified: "打开摄像头，拍摄前方环境并分析",
      english: "Open the camera, capture the area ahead, and analyze it"
    )
  }

  var retakeButtonTitle: String {
    localized(traditional: "重新拍照", simplified: "重新拍照", english: "Retake Photo")
  }

  var retakeButtonAccessibility: String {
    localized(traditional: "重新拍攝前方環境", simplified: "重新拍摄前方环境", english: "Retake a photo of the area ahead")
  }

  var pauseButtonTitle: String {
    localized(traditional: "暫停識別", simplified: "暂停识别", english: "Pause")
  }

  var pauseButtonAccessibility: String {
    localized(traditional: "暫停識別", simplified: "暂停识别", english: "Pause recognition")
  }

  var simulateHighRiskButtonTitle: String {
    localized(traditional: "模擬高風險", simplified: "模拟高风险", english: "Simulate High Risk")
  }

  var simulateHighRiskButtonAccessibility: String {
    localized(traditional: "模擬高風險場景", simplified: "模拟高风险场景", english: "Simulate a high-risk scene")
  }

  var emergencyHelpButtonTitle: String {
    localized(traditional: "緊急求助", simplified: "紧急求助", english: "Emergency Help")
  }

  var emergencyHelpButtonAccessibility: String {
    localized(traditional: "緊急求助按鈕", simplified: "紧急求助按钮", english: "Emergency help button")
  }

  var safetyTitle: String {
    localized(traditional: "安全提示", simplified: "安全提示", english: "Safety Notice")
  }

  var safetyText: String {
    localized(
      traditional: "本 App 為教育與演示原型。AI 描述可能出錯、遺漏或延遲，不能作為行走或避障指令，也不能代替導盲杖、導盲犬或真人協助。",
      simplified: "本 App 是教育与演示原型。AI 描述可能错误、遗漏或延迟，不能作为行走或避障指令，也不能替代盲杖、导盲犬或真人协助。",
      english: "This is an educational prototype. AI descriptions may be inaccurate, incomplete or delayed. Never rely on them for walking guidance, and do not replace a cane, guide dog or human assistance."
    )
  }

  var cameraUnavailableAlert: String {
    localized(
      traditional: "目前設備無法使用攝像頭。請使用真實 iPhone 測試，Simulator 可能無法打開相機。",
      simplified: "当前设备无法使用摄像头。请使用真实 iPhone 测试，Simulator 可能无法打开相机。",
      english: "The camera is not available on this device. Please test on a real iPhone. The simulator may not open the camera."
    )
  }

  var cameraUnavailableSpeech: String {
    localized(
      traditional: "目前設備無法使用攝像頭。請使用真實 iPhone 測試。",
      simplified: "当前设备无法使用摄像头。请使用真实 iPhone 测试。",
      english: "The camera is not available on this device. Please test on a real iPhone."
    )
  }

  var cameraPrompt: String {
    localized(
      traditional: "麻煩將部電話對住前面，然後影相。",
      simplified: "请将手机对准前方，然后拍照。",
      english: "Point the phone forward, then take a photo."
    )
  }

  var analyzingSpeech: String {
    localized(traditional: "而家分析緊前面嘅環境。", simplified: "正在分析前方环境。", english: "Analyzing the area ahead.")
  }

  var pausedSpeech: String {
    localized(traditional: "而家停止識別前面個環境。", simplified: "已暂停识别。", english: "Recognition paused.")
  }

  var emergencyHelpSpeech: String {
    localized(
      traditional: "緊急求助功能會喺之後嘅版本先加入，麻煩先聯絡返身邊嘅人。",
      simplified: "紧急求助功能将在后续版本加入。请先联系身边的人。",
      english: "Emergency help will be added in a later version. Please contact someone nearby first."
    )
  }

  func statusAccessibilityLabel(statusText: String) -> String {
    localized(
      traditional: "目前狀態，\(statusText)",
      simplified: "当前状态，\(statusText)",
      english: "Current status, \(statusText)"
    )
  }

  func resultAccessibilityLabel(response: String, riskLevel: String, obstacle: String) -> String {
    localized(
      traditional: "AI 提示，\(response)。風險等級，\(riskLevel)。主要情況，\(obstacle)。",
      simplified: "AI 提示，\(response)。风险等级，\(riskLevel)。主要情况，\(obstacle)。",
      english: "AI guidance, \(response). Risk level, \(riskLevel). Main situation, \(obstacle)."
    )
  }

  private func localized(traditional: String, simplified: String, english: String) -> String {
    switch language {
    case .traditionalChinese:
      return traditional
    case .simplifiedChinese:
      return simplified
    case .english:
      return english
    }
  }
}
