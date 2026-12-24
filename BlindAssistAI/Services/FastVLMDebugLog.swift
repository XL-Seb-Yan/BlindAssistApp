import Foundation
import Combine

// This panel and its verbose output are only included in Debug builds.
// Raw text can reveal details in the camera scene; remove logs before distribution.
#if DEBUG
@MainActor
final class FastVLMDebugLog: ObservableObject {
    static let shared = FastVLMDebugLog()

    @Published private(set) var stage = "尚未开始分析"
    @Published private(set) var parseStatus = "尚未收到文本"
    @Published private(set) var lastRawOutput = ""
    @Published private(set) var latencyText = "—"
    @Published private(set) var lines: [String] = []

    private let maxLines = 36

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

    func modelOutput(raw: String, usable: Bool, milliseconds: Double) {
        lastRawOutput = raw
        latencyText = String(format: "%.0f ms", milliseconds)
        parseStatus = "usableDescription=\(usable)"
        event("FastVLM 已返回文本", detail: "\(parseStatus), \(latencyText)")
        print("[BlindAssistDebug] RAW BEGIN\n\(lastRawOutput)\n[BlindAssistDebug] RAW END")
    }

    func reset() {
        stage = "已清空"
        parseStatus = "尚未收到文本"
        lastRawOutput = ""
        latencyText = "—"
        lines = []
        print("[BlindAssistDebug] Log cleared")
    }

    func report() -> String {
        "BlindAssist FastVLM diagnostics (DEBUG only)\n" +
        "Stage: \(stage)\n" +
        "Text processing: \(parseStatus)\n" +
        "Latency: \(latencyText)\n" +
        "\nRAW MODEL OUTPUT:\n\(lastRawOutput)\n" +
        "\nEVENTS:\n\(lines.joined(separator: "\n"))"
    }
}
#endif
