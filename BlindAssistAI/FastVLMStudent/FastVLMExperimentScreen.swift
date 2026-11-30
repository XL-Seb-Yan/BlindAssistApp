import SwiftUI

/// FastVLM 与豆包对比实验页面。
/// 特意不提供“继续走”“向左走”等未经验证的导航指令。
struct FastVLMExperimentScreen: View {
    @StateObject private var vm = FastVLMExperimentViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("FastVLM 0.5B — On-device Vision")
                    .font(.headline)
                Text("Research demo: descriptions are not safe walking guidance.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // 复用 Jason 分支已有的预览层，不再启动第二套摄像头。
                LiveCameraPreview(session: vm.camera.session)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(alignment: .bottomLeading) {
                        Text(vm.running ? "Live camera" : "Camera stopped")
                            .font(.caption).padding(8)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.65))
                    }

                Text(vm.localStatus)
                    .font(.subheadline)
                // 手动加载模型，方便区分界面问题和模型加载问题。
                Button("Load FastVLM Model") {
                    Task {
                        print("[FastVLM] User requested model loading")
                        await vm.prepareModel()
                        print("[FastVLM] Model loading task finished")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isLoadingModel)
                HStack {
                    Text("Local analyses: \(vm.localCount)")
                    Spacer()
                    Text(String(format: "%.0f ms", vm.localLatencyMs))
                }
                .font(.caption.monospacedDigit())

                Text(vm.localText.isEmpty ? "No local result yet" : vm.localText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))

                Toggle("Allow automatic Doubao fallback", isOn: $vm.allowCloudFallback)
                    .disabled(vm.running)
                Text("Enable only when testing with non-private images and an authorized cloud API.")
                    .font(.caption).foregroundStyle(.secondary)

                Text(vm.cloudStatus)
                    .font(.caption).foregroundStyle(.secondary)
                if !vm.cloudText.isEmpty {
                    Text(vm.cloudText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                }

                HStack {
                    Button(vm.running ? "Stop" : "Start local analysis") {
                        if vm.running { vm.stop() } else { vm.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!vm.running && vm.isLoadingModel)

                    Button("Ask Doubao") { vm.requestCloudManually() }
                        .buttonStyle(.bordered)
                        .disabled(!vm.running || !vm.allowCloudFallback)
                }
            }
            .padding()
        }
        .navigationTitle("FastVLM Experiment")
        .onDisappear { vm.stop() }
    }
}
