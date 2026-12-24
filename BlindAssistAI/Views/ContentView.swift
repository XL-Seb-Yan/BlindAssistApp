import SwiftUI
#if DEBUG
import UIKit
#endif

struct ContentView: View {
  @StateObject private var viewModel = AssistantViewModel()
  #if DEBUG
  @StateObject private var debugLog = FastVLMDebugLog.shared
  #endif
    @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    NavigationStack {
      ZStack {
        LinearGradient(
          colors: [
            Color.black,
            Color(red: 0.06, green: 0.08, blue: 0.16)
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .ignoresSafeArea()

        ScrollView {
          VStack(spacing: 24) {
            headerSection
            recognitionModeSection
            cameraPreviewSection
            statusCard
            resultCard
            #if DEBUG
            debugPanel
            #endif
            actionButtons
            safetyNotice
          }
          .padding()
        }
      }
      .navigationTitle("BlindAssist AI")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            viewModel.toggleLanguage()
          } label: {
            Text(viewModel.language.toggleTitle)
              .fontWeight(.semibold)
          }
          .accessibilityLabel(viewModel.language.toggleAccessibilityLabel)
        }
      }
      .sheet(isPresented: $viewModel.showCamera) {
        CameraPicker { image in
          viewModel.handleCapturedImage(image)
        }
      }
      .alert(viewModel.text.alertTitle, isPresented: $viewModel.showAlert) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(viewModel.alertMessage)
      }
      .onChange(of: scenePhase) { _, phase in
          if phase != .active {
              viewModel.stopContinuousMode()
          }
      }
      .onDisappear {
          viewModel.stopContinuousMode()
      }
    }
  }

  private var headerSection: some View {
    VStack(spacing: 12) {
      Image(systemName: "eye.circle.fill")
        .font(.system(size: 72))
        .foregroundColor(.blue)
        .accessibilityHidden(true)

      Text(viewModel.text.headerTitle)
        .font(.largeTitle)
        .fontWeight(.bold)
        .foregroundColor(.white)
        .multilineTextAlignment(.center)

      Text(viewModel.text.headerSubtitle)
        .font(.body)
        .foregroundColor(.white.opacity(0.8))
        .multilineTextAlignment(.center)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(viewModel.text.headerAccessibilityLabel)
  }

  /// 首页选择本地还是云端，原有摄像头和结果卡片都共用。
  private var recognitionModeSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("识别引擎")
        .font(.headline)
        .foregroundColor(.white)

      Picker("识别引擎", selection: Binding(
        get: { viewModel.recognitionMode },
        set: { viewModel.selectRecognitionMode($0) }
      )) {
        ForEach(RecognitionMode.allCases) { mode in
          Text(mode.rawValue).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .accessibilityLabel("选择视觉分析引擎")

      if viewModel.recognitionMode == .fastVLM {
        HStack(spacing: 12) {
          Button(viewModel.fastVLMIsReady ? "模型已加载" : "加载 FastVLM 模型") {
            viewModel.loadFastVLM()
          }
          .buttonStyle(.borderedProminent)
          .disabled(viewModel.fastVLMIsReady || viewModel.fastVLMIsLoading)

          if viewModel.fastVLMIsLoading {
            ProgressView().tint(.white)
          }
        }
        Text(viewModel.fastVLMStatus)
          .font(.footnote)
          .foregroundColor(.white.opacity(0.8))
        if viewModel.lastLocalLatencyMs > 0 {
          Text(String(format: "上次本地推理：%.0f ms", viewModel.lastLocalLatencyMs))
            .font(.caption.monospacedDigit())
            .foregroundColor(.white.opacity(0.7))
        }
        Text("实验模式：场景描述和初步潜在风险提醒（未经验证）；不提供行走方向。")
          .font(.caption)
          .foregroundColor(.yellow)
      } else {
        Text("豆包云端模式：保留原有拍照、连续分析和语音反馈。")
          .font(.caption)
          .foregroundColor(.white.opacity(0.8))
      }
    }
    .padding()
    .background(Color.white.opacity(0.12))
    .cornerRadius(20)
  }

  #if DEBUG
  // Expand this panel to inspect pipeline stage, raw model text and parsing.
  // It is compiled only in Debug builds and never appears in a Release app.
  private var debugPanel: some View {
    DisclosureGroup {
      VStack(alignment: .leading, spacing: 10) {
        Text("阶段：\(debugLog.stage)")
        Text("文本处理：\(debugLog.parseStatus)")
        Text("上次本地耗时：\(debugLog.latencyText)")
        Divider()
        Text("FastVLM 原始返回：").fontWeight(.semibold)
        ScrollView(.vertical) {
          Text(debugLog.lastRawOutput.isEmpty ? "尚未收到模型输出" : debugLog.lastRawOutput)
            .font(.system(.caption, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 160)
        Divider()
        Text("执行日志：").fontWeight(.semibold)
        ScrollView(.vertical) {
          Text(debugLog.lines.joined(separator: "\n"))
            .font(.system(.caption, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(maxHeight: 160)
        HStack {
          Button("复制日志") {
            UIPasteboard.general.string = debugLog.report()
          }
          .buttonStyle(.bordered)
          Button("清空") { debugLog.reset() }
            .buttonStyle(.bordered)
        }
        Text("仅 Debug 显示。原始文字可能含有私人场景信息，分享前请检查并隐去敏感内容。")
          .font(.caption2)
          .foregroundColor(.yellow)
      }
      .font(.footnote)
      .padding(.top, 10)
    } label: {
      Label("FastVLM 调试面板（Debug）", systemImage: "ladybug")
        .font(.headline)
    }
    .tint(.white)
    .foregroundColor(.white)
    .padding()
    .background(Color.white.opacity(0.12))
    .cornerRadius(16)
  }
  #endif

  private var cameraPreviewSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(viewModel.text.cameraSectionTitle)
        .font(.headline)
        .foregroundColor(.white.opacity(0.7))

      ZStack {
        RoundedRectangle(cornerRadius: 20)
          .fill(Color.white.opacity(0.1))
          .frame(height: 220)
          
          if viewModel.isContinuousMode {
              LiveCameraPreview(session: viewModel.liveCamera.session)
                  .frame(height: 220)
                  .clipShape(RoundedRectangle(cornerRadius: 20))
          } else if let image = viewModel.capturedImage {
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(height: 220)
            .clipped()
            .cornerRadius(20)
        } else {
          VStack(spacing: 10) {
            Image(systemName: "camera.fill")
              .font(.system(size: 42))
              .foregroundColor(.white.opacity(0.7))

            Text(viewModel.text.noPhotoText)
              .foregroundColor(.white.opacity(0.7))
          }
        }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(viewModel.capturedImage == nil ? viewModel.text.noPhotoText : viewModel.text.photoCapturedAccessibilityLabel)
  }

  private var statusCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(viewModel.text.currentStatusTitle)
        .font(.headline)
        .foregroundColor(.white.opacity(0.7))

      HStack {
        Circle()
          .fill(viewModel.statusColor)
          .frame(width: 18, height: 18)
          .accessibilityHidden(true)

        Text(viewModel.statusText)
          .font(.title2)
          .fontWeight(.bold)
          .foregroundColor(.white)

        Spacer()
      }
    }
    .padding()
    .background(Color.white.opacity(0.12))
    .cornerRadius(20)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(viewModel.text.statusAccessibilityLabel(statusText: viewModel.statusText))
  }

  private var resultCard: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(viewModel.text.aiTipTitle)
        .font(.headline)
        .foregroundColor(.white.opacity(0.7))

      Text(viewModel.spokenResponseText)
        .font(.title2)
        .fontWeight(.semibold)
        .foregroundColor(.white)
        .fixedSize(horizontal: false, vertical: true)

      Divider()
        .background(Color.white.opacity(0.3))

      VStack(alignment: .leading, spacing: 8) {
        if viewModel.recognitionMode == .doubao {
          infoRow(title: viewModel.text.riskLevelTitle, value: viewModel.riskLevelText)
        } else {
          infoRow(title: viewModel.language == .english ? "Potential risk (unverified)" :
                    (viewModel.language == .traditionalChinese ? "潛在風險（未驗證）" : "潜在风险（未验证）"),
                  value: viewModel.riskLevelText)
        }
        if let spatial = viewModel.latestResult.spatialObservation {
          if viewModel.recognitionMode == .doubao {
            infoRow(title: viewModel.text.mainSituationTitle, value: viewModel.mainObstacleText)
          } else {
          infoRow(title: viewModel.language == .english ? "Scene description (original English)" : (viewModel.language == .traditionalChinese ? "場景描述（英文原文）" : "场景描述（英文原文）"), value: spatial.sceneDescription.isEmpty ? "—" : spatial.sceneDescription)
          }
          infoRow(title: viewModel.language == .english ? "Described objects and image positions" : (viewModel.language == .traditionalChinese ? "描述物體及畫面位置" : "描述物体及画面位置"), value: spatial.obstacles.isEmpty ? "—" : SpatialFeedbackGenerator().objectList(spatial, language: viewModel.language))
          infoRow(title: viewModel.language == .english ? "Uncertainty" : (viewModel.language == .traditionalChinese ? "不確定性" : "不确定性"), value: viewModel.language == .english ? "Model observations and positions are unverified; distance and route are unknown." : (viewModel.language == .traditionalChinese ? "模型描述及位置未經驗證；距離和路線未知。" : "模型描述及位置未经验证；距离和路线未知。"))
          infoRow(title: viewModel.language == .english ? "Source" : "识别来源", value: viewModel.recognitionMode == .doubao ? "Doubao" : "FastVLM")
        } else {
          infoRow(title: viewModel.text.mainSituationTitle, value: viewModel.mainObstacleText)
          infoRow(title: viewModel.language == .english ? "Source" : "识别来源", value: viewModel.recognitionMode.rawValue)
        }
      }
    }
    .padding()
    .background(viewModel.resultBackgroundColor)
    .cornerRadius(20)
    .accessibilityElement(children: .contain)
  }

  private func infoRow(title: String, value: String) -> some View {
    HStack(alignment: .top) {
      Text(title + "：")
        .font(.body)
        .foregroundColor(.white.opacity(0.75))

      Text(value)
        .font(.body)
        .fontWeight(.medium)
        .foregroundColor(.white)

      Spacer()
    }
  }

  private var actionButtons: some View {
    VStack(spacing: 14) {
        // FastVLM 独立试验入口：原有拍照和云端连续模式不变。
        NavigationLink {
            FastVLMExperimentScreen()
        } label: {
            Label("FastVLM 本地视觉实验", systemImage: "brain.head.profile")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
        }
        .buttonStyle(.borderedProminent)
        .disabled(viewModel.isContinuousMode)

        LargeActionButton(
            title: viewModel.isContinuousMode ? "停止连续识别" : "开始连续识别",
            systemImage: viewModel.isContinuousMode ? "stop.fill" : "video.fill",
            backgroundColor: viewModel.isContinuousMode ? .red : .green,
            action: {
                if viewModel.isContinuousMode {
                    viewModel.stopContinuousMode()
                } else {
                    viewModel.startContinuousMode()
                }
            },
            accessibilityText: viewModel.isContinuousMode ? "停止连续识别" : "开始连续识别"
        )
      LargeActionButton(
        title: viewModel.text.scanButtonTitle,
        systemImage: "camera.fill",
        backgroundColor: .green,
        action: {
          viewModel.openCamera()
        },
        accessibilityText: viewModel.text.scanButtonAccessibility
      )

      LargeActionButton(
        title: viewModel.text.retakeButtonTitle,
        systemImage: "arrow.clockwise.camera.fill",
        backgroundColor: .blue,
        action: {
          viewModel.openCamera()
        },
        accessibilityText: viewModel.text.retakeButtonAccessibility
      )

      LargeActionButton(
        title: viewModel.text.pauseButtonTitle,
        systemImage: "pause.fill",
        backgroundColor: .orange,
        action: {
          viewModel.pause()
        },
        accessibilityText: viewModel.text.pauseButtonAccessibility
      )

      LargeActionButton(
        title: viewModel.text.simulateHighRiskButtonTitle,
        systemImage: "exclamationmark.triangle.fill",
        backgroundColor: .red,
        action: {
          viewModel.simulateHighRisk()
        },
        accessibilityText: viewModel.text.simulateHighRiskButtonAccessibility
      )

      LargeActionButton(
        title: viewModel.text.emergencyHelpButtonTitle,
        systemImage: "phone.fill",
        backgroundColor: .purple,
        action: {
          viewModel.emergencyHelp()
        },
        accessibilityText: viewModel.text.emergencyHelpButtonAccessibility
      )
    }
  }

  private var safetyNotice: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(viewModel.text.safetyTitle)
        .font(.headline)
        .foregroundColor(.yellow)

      Text(viewModel.text.safetyText)
        .font(.footnote)
        .foregroundColor(.white.opacity(0.78))
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding()
    .background(Color.yellow.opacity(0.12))
    .cornerRadius(16)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(viewModel.text.safetyTitle), \(viewModel.text.safetyText)")
  }
}

#Preview {
  ContentView()
}
