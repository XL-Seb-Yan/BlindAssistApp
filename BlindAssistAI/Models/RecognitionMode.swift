import Foundation

/// 在同一个 BlindAssist 首页中选择当前识别引擎。
/// 切换模式不会同时启动两套模型或两套摄像头。
enum RecognitionMode: String, CaseIterable, Identifiable {
    case doubao = "豆包云端"
    case fastVLM = "FastVLM 本地"

    var id: String { rawValue }
}
