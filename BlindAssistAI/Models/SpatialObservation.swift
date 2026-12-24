import Foundation

enum HorizontalPosition: String, Codable { case left, center, right, unknown }
enum ObstacleCategory: String, Codable { case chair, stairs, step, vehicle, obstacle, drop, table, person }
enum ObservationSource: String, Codable { case fastVLM, doubao, detector, mock }
struct NormalizedBox: Codable { let x: Double, y: Double, width: Double, height: Double }
struct DetectedObstacle: Codable {
    let category: ObstacleCategory
    let imagePosition: HorizontalPosition
    let confidence: Float?
    let boundingBox: NormalizedBox?
    let source: ObservationSource
    var identificationUncertain: Bool = false
}
struct SpatialObservation: Codable {
    let sceneDescription: String
    let obstacles: [DetectedObstacle]
    // Ambiguity in the description. Source separately records whether positions are language estimates.
    let isUncertain: Bool
    var hasUsableDescription: Bool {
        !sceneDescription.isEmpty
    }
}
/// Tokens accompany frames and inference replies across asynchronous boundaries.
struct RecognitionRun {
    private(set) var token = 0
    mutating func invalidate() { token += 1 }
    func accepts(_ candidate: Int) -> Bool { candidate == token }
}
protocol ObstacleLocalizing { func observe(_ description: String) -> SpatialObservation }

/// Conservative English text extraction, not image detection or geometric localization.
struct FastVLMCoarseLocalizer: ObstacleLocalizing {
    var source: ObservationSource = .fastVLM

    private func matches(_ pattern: String, _ text: String) -> [NSTextCheckingResult] {
        let regex = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }
    private func contains(_ pattern: String, _ text: String) -> Bool { !matches(pattern, text).isEmpty }
    private func category(for word: String) -> ObstacleCategory {
        switch word {
        case "chair", "chairs": return .chair
        case "stair", "stairs": return .stairs
        case "step", "steps": return .step
        case "vehicle", "vehicles", "car", "cars": return .vehicle
        case "drop", "drops": return .drop
        case "table", "tables": return .table
        case "person", "persons", "people": return .person
        default: return .obstacle
        }
    }
    func observe(_ description: String) -> SpatialObservation {
        let raw = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let echoes = ["reply with", "keys: scene", "describe only", "look at this image", "example:", "json object", "describe the visible objects"]
        guard !raw.isEmpty, !echoes.contains(where: raw.lowercased().contains) else {
            return SpatialObservation(sceneDescription: "", obstacles: [], isUncertain: true)
        }
        let unsafe = #"\b(safe|no hazards|(?:path|route|way) is clear|(?:turn|walk|move|go|proceed|continue) (?:to the )?(?:left|right|forward|ahead|straight))\b"#
        guard !raw.contains("{"), !contains(unsafe, raw) else {
            return SpatialObservation(sceneDescription: "", obstacles: [], isUncertain: true)
        }

        let noun = #"\b(chairs?|stairs?|steps?|vehicles?|cars?|obstacles?|drops?|tables?|persons?|people)\b"#
        var objects: [DetectedObstacle] = []
        var denied: Set<ObstacleCategory> = []
        for sentence in raw.lowercased().components(separatedBy: CharacterSet(charactersIn: ".;!?\n")) {
            // Keep position alternatives together. Split conjunctions introducing a new subject.
            let clauses = sentence.replacingOccurrences(
                of: #"\s*(?:,\s*(?:and\s+)?|\band\s+|\bbut\s+)(?=(?:there\s+|a\s+|an\s+|the\s+|no\s+|possibly\s+|chairs?\b|stairs?\b|steps?\b|vehicles?\b|cars?\b|obstacles?\b|drops?\b|tables?\b|persons?\b|people\b))"#,
                with: "|", options: .regularExpression
            ).components(separatedBy: "|")
            var coordinatedNegative = false
            var sharedPosition = false
            var sharedHedge = false
            for clause in clauses {
                let nouns = matches(noun, clause)
                guard !nouns.isEmpty else { continue }
                let negated = contains(#"\b(no|not|without|neither)\b"#, clause)
                let independent = contains(#"\b(is|are|there)\b"#, clause)
                if negated || (coordinatedNegative && !independent) {
                    for match in nouns { denied.insert(category(for: (clause as NSString).substring(with: match.range))) }
                    coordinatedNegative = true
                    continue
                }
                coordinatedNegative = false
                let locations = [(HorizontalPosition.left, "left"), (.right, "right"), (.center, "center|centre|middle")]
                let places = locations.filter { contains(#"\b(?:"# + $0.1 + #")\b"#, clause) }
                let hedged = (sharedHedge && !independent) || contains(#"\b(may|might|maybe|possibly|possible|perhaps|unclear|uncertain|or)\b"#, clause)
                let relative = contains(#"\b(left|right) of\b"#, clause)
                let ambiguous = nouns.count > 1 || places.count != 1 || relative || sharedPosition
                let position: HorizontalPosition = ambiguous ? .unknown : places[0].0
                let pair = nouns.count == 1 && contains(#"\btwo \w+s\b.*\bone on each side\b"#, clause)
                for match in nouns {
                    let word = (clause as NSString).substring(with: match.range)
                    let category = category(for: word)
                    for place in pair ? [HorizontalPosition.left, .right] : [position] {
                        objects.append(.init(category: category, imagePosition: place, confidence: nil,
                                             boundingBox: nil, source: source, identificationUncertain: hedged))
                    }
                }
                sharedHedge = hedged
                sharedPosition = places.isEmpty && !independent
            }
        }
        for index in objects.indices where denied.contains(objects[index].category) {
            objects[index].identificationUncertain = true
        }
        let ambiguous = objects.isEmpty || objects.contains { $0.identificationUncertain || $0.imagePosition == .unknown }
        return SpatialObservation(sceneDescription: raw, obstacles: objects, isUncertain: ambiguous)
    }
}
struct MockObstacleLocalizer: ObstacleLocalizing {
    let observation: SpatialObservation
    func observe(_ description: String) -> SpatialObservation { observation }
}

/// Accept natural language first, with compatibility for the previous JSON response shape.
enum FastVLMSceneProcessor {
    static func process(_ raw: String) -> SpatialObservation {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```"),
           let json = FastVLMObservationParser.parse(raw) {
            var scene = FastVLMCoarseLocalizer().observe(json.scene)
            // Explicit legacy hazard is useful only when the scene did not already describe it.
            if scene.obstacles.isEmpty, scene.hasUsableDescription,
               !json.scene.lowercased().contains("no "), !json.scene.lowercased().contains("not "),
               !json.scene.lowercased().contains("without "), let category = ObstacleCategory(rawValue: json.hazard),
               !scene.sceneDescription.isEmpty {
                let object = DetectedObstacle(category: category, imagePosition: HorizontalPosition(rawValue: json.position) ?? .unknown, confidence: nil, boundingBox: nil, source: .fastVLM, identificationUncertain: json.uncertain)
                scene = SpatialObservation(sceneDescription: scene.sceneDescription, obstacles: [object], isUncertain: true)
            }
            if scene.obstacles.count == 1, scene.obstacles[0].imagePosition == .unknown,
               scene.obstacles[0].category.rawValue == json.hazard,
               let position = HorizontalPosition(rawValue: json.position), position != .unknown {
                let old = scene.obstacles[0]
                let updated = DetectedObstacle(category: old.category, imagePosition: position, confidence: nil, boundingBox: nil, source: .fastVLM, identificationUncertain: old.identificationUncertain)
                scene = SpatialObservation(sceneDescription: scene.sceneDescription, obstacles: [updated], isUncertain: true)
            }
            if json.uncertain && !scene.obstacles.isEmpty {
                let uncertainObjects = scene.obstacles.map { item -> DetectedObstacle in
                    var copy = item
                    copy.identificationUncertain = true
                    return copy
                }
                scene = SpatialObservation(sceneDescription: scene.sceneDescription, obstacles: uncertainObjects, isUncertain: true)
            }
            return scene
        }
        return FastVLMCoarseLocalizer().observe(raw)
    }
}
