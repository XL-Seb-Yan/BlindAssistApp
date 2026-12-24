import Foundation

enum HorizontalPosition: String, Codable { case left, center, right, unknown }
enum ObstacleCategory: String, Codable { case chair, stairs, vehicle, obstacle, drop }
enum ObservationSource: String, Codable { case fastVLM, detector, mock }

struct NormalizedBox: Codable {
    let x: Double, y: Double, width: Double, height: Double
}
struct DetectedObstacle: Codable {
    let category: ObstacleCategory
    let imagePosition: HorizontalPosition
    let confidence: Float?
    // Detector coordinates must be normalized to the image; language estimates have no box.
    let boundingBox: NormalizedBox?
    let source: ObservationSource
}
struct SpatialObservation: Codable {
    let sceneDescription: String
    let obstacles: [DetectedObstacle]
    let isUncertain: Bool
}
protocol ObstacleLocalizing {
    func observe(_ description: String) -> SpatialObservation
}

/// Extracts only simple, explicitly stated English observations. It is not a detector.
struct FastVLMCoarseLocalizer: ObstacleLocalizing {
    func observe(_ description: String) -> SpatialObservation {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let echoes = ["reply with", "keys: scene", "describe only", "look at this image", "example:", "json object", "describe the visible objects"]
        let unusable = text.isEmpty || echoes.contains(where: lower.contains)
        if unusable { return SpatialObservation(sceneDescription: "", obstacles: [], isUncertain: true) }
        // Negation, ambiguity and malformed structured output cannot support object extraction.
        let ambiguous = (" " + lower).contains(" no ") || [ "not ", "without ", "maybe", "might", "unclear", "uncertain", " or ", "{", "}", "safe to", "turn left", "turn right", "go forward"].contains(where: lower.contains)
        if ambiguous { return SpatialObservation(sceneDescription: text, obstacles: [], isUncertain: true) }
        let clauses = lower.components(separatedBy: CharacterSet(charactersIn: ",.;"))
        var objects: [DetectedObstacle] = []
        for clause in clauses {
            let categories: [(String, ObstacleCategory)] = [("chair", .chair), ("stair", .stairs), ("step", .stairs), ("vehicle", .vehicle), ("car", .vehicle), ("obstacle", .obstacle), ("drop", .drop)]
            let matches = categories.filter { clause.contains($0.0) }
            // Position is only associated when the clause contains one category and one position.
            let positions = [HorizontalPosition.left, .center, .right].filter { clause.contains($0.rawValue) || ($0 == .center && clause.contains("middle")) }
            for category in Set(matches.map { $0.1 }) {
                let position: HorizontalPosition = matches.count == 1 && positions.count == 1 ? positions[0] : .unknown
                objects.append(DetectedObstacle(category: category, imagePosition: position, confidence: nil, boundingBox: nil, source: .fastVLM))
            }
        }
        return SpatialObservation(sceneDescription: text, obstacles: objects, isUncertain: true)
    }
}
struct MockObstacleLocalizer: ObstacleLocalizing {
    let observation: SpatialObservation
    func observe(_ description: String) -> SpatialObservation { observation }
}
