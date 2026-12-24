import Foundation

@main struct SpatialFixtures {
    static func main() {
        let localizer = FastVLMCoarseLocalizer()
        let engine = SpatialRiskAssessmentEngine()
        let chair = localizer.observe("A chair on the left")
        precondition(chair.obstacles.count == 1 && chair.obstacles[0].imagePosition == .left)
        precondition(engine.assess(chair).level == .unknown)
        let stairs = localizer.observe("A chair on the left, stairs in the center")
        precondition(stairs.obstacles.count == 2)
        precondition(stairs.obstacles.contains { $0.category == .stairs && $0.imagePosition == .center })
        let feedback = SpatialFeedbackGenerator().make(stairs, assessment: engine.assess(stairs))
        precondition(feedback.english.contains("stairs") && !feedback.english.contains("walk"))
        precondition(localizer.observe("").isUncertain)
        precondition(localizer.observe("Reply with a JSON object").sceneDescription.isEmpty)
        let invalid = localizer.observe("{\"scene\":\"a chair\"")
        precondition(!invalid.sceneDescription.isEmpty && invalid.obstacles.isEmpty)
        precondition(localizer.observe("No chair is visible").obstacles.isEmpty)
        precondition(engine.assess(localizer.observe("An empty room")).level == .unknown)
        precondition(localizer.observe("chair on the left or right").obstacles.isEmpty)
        let conflicting = SpatialObservation(sceneDescription: "conflicting", obstacles: [
            DetectedObstacle(category: .chair, imagePosition: .left, confidence: 0.9, boundingBox: NormalizedBox(x: 0, y: 0, width: 0.2, height: 0.2), source: .detector),
            DetectedObstacle(category: .chair, imagePosition: .right, confidence: 0.9, boundingBox: NormalizedBox(x: 0.8, y: 0, width: 0.2, height: 0.2), source: .detector)
        ], isUncertain: false)
        precondition(engine.assess(conflicting).level == .unknown)
        let json = #"{"riskLevel":"unknown","mainObstacle":{"traditionalChinese":"x","simplifiedChinese":"x","english":"x"},"direction":"unknown","spokenResponse":{"traditionalChinese":"x","simplifiedChinese":"x","english":"x"}}"#
        precondition((try! JSONDecoder().decode(VisionAnalysisResult.self, from: Data(json.utf8))).spatialObservation == nil)
        print("Spatial fixtures passed")
    }
}
