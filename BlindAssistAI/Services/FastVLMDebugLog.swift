import Foundation
import Combine

// This panel and its verbose output are only included in Debug builds.
// Raw text can reveal details in the camera scene; remove logs before distribution.
#if DEBUG
@MainActor
final class FastVLMDebugLog: ObservableObject {
    static let shared = FastVLMDebugLog()

    @Published private(set) var stage = "尚未开始分析"
    @Published private(set) var parseStatus = "尚未收到 JSON"
    @Published private(set) var lastRawOutput = ""
    @Published private(set) var latencyText = "—"
    @Published private(set) var lines: [String] = []

    private let maxLines = 36
    private let maxRawLength = 1600

    private init() {}

    // Record a pipeline event both on the iPhone screen and in Xcode's console.
    func event(_ name: String, detail: String = "") {
        stage = name
        let stamp = Date().formatted(date: .omitted, time: .standard)
        let record = "[\(stamp)] \(name)" + (detail.isEmpty ? "" : " | \(detail)")
        lines.append(record)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        print("[BlindAssistDebug] \(record)")
    }

    // Distinguish visual observations from whether the JSON is valid.
    func modelOutput(
        raw: String,
        isValidJSON: Bool,
        hazard: String?,
        position: String?,
        uncertain: Bool?,
        milliseconds: Double
    ) {
        lastRawOutput = String(raw.prefix(maxRawLength))
        latencyText = String(format: "%.0f ms", milliseconds)

        if isValidJSON {
            parseStatus = "有效 JSON | hazard=\(hazard ?? "unknown"), position=\(position ?? "unknown"), uncertain=\(uncertain.map(String.init(describing:)) ?? "?")"
        } else {
            parseStatus = "无法解析为预期 JSON（不等于视觉模型完全没有识别）"
        }
        event("FastVLM 已返回文本", detail: "JSON valid=\(isValidJSON), \(latencyText)")

        // Intentionally limit log size, but preserve the full first 1600 characters
        // for local diagnosis of incomplete JSON / VISIBLE legacy responses.
        print("[BlindAssistDebug] RAW BEGIN\n\(lastRawOutput)\n[BlindAssistDebug] RAW END")
    }

    func reset() {
        stage = "已清空"
        parseStatus = "尚未收到 JSON"
        lastRawOutput = ""
        latencyText = "—"
        lines = []
        print("[BlindAssistDebug] Log cleared")
    }

    func report() -> String {
        "BlindAssist FastVLM diagnostics (DEBUG only)\n" +
        "Stage: \(stage)\n" +
        "JSON: \(parseStatus)\n" +
        "Latency: \(latencyText)\n" +
        "\nRAW MODEL OUTPUT:\n\(lastRawOutput)\n" +
        "\nEVENTS:\n\(lines.joined(separator: "\n"))"
    }
}
#endif
