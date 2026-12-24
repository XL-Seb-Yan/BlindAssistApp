import Foundation

@main struct SpatialFixtures {
    static func main() {
        let parser = FastVLMSceneProcessor.self
        let engine = SpatialRiskAssessmentEngine()
        let chair = parser.process("A chair on the left.")
        precondition(chair.hasUsableDescription && chair.obstacles.count == 1 && chair.obstacles[0].imagePosition == .left)
        precondition(engine.assess(chair).action == .caution && engine.assess(chair).level == .unknown)
        let multi = parser.process("A chair on the left and stairs in the center.")
        precondition(multi.obstacles.count == 2 && multi.obstacles[0].imagePosition == .left && multi.obstacles[1].imagePosition == .center)
        let table = parser.process("There is a table on the right and a person in the middle.")
        precondition(table.obstacles.map(\.imagePosition) == [.right, .center])
        let repeatObjects = parser.process("Two chairs are visible, one on each side.")
        precondition(repeatObjects.obstacles.map(\.imagePosition) == [.left, .right])
        precondition(parser.process("A chair on the left and a chair on the right.").obstacles.count == 2)
        precondition(parser.process("No stairs are visible.").obstacles.isEmpty)
        precondition(parser.process("A staircase and a wheelchair are visible.").obstacles.isEmpty)
        precondition(parser.process("A chair on the left or right.").obstacles.first?.imagePosition == .unknown)
        let possible = parser.process("There may be a step near the doorway.")
        precondition(possible.hasUsableDescription && possible.obstacles.first?.identificationUncertain == true && possible.obstacles.first?.imagePosition == .unknown)
        precondition(engine.assess(possible).action == .stopAndCheck && engine.assess(possible).evidence.contains("step"))
        precondition(!parser.process("").hasUsableDescription)
        precondition(!parser.process("Describe the visible objects and their positions").hasUsableDescription)
        precondition(!parser.process("It is safe to walk forward.").hasUsableDescription)
        precondition(!parser.process("The path is safe.").hasUsableDescription)
        precondition(parser.process("No stairs or chairs are visible.").obstacles.isEmpty)
        precondition(jsonPositionTest())
        precondition(parser.process("An unfamiliar room.").hasUsableDescription && engine.assess(parser.process("An unfamiliar room.")).action == .requestMoreInformation)
        let json = parser.process(#"{"scene":"stairs near a doorway","hazard":"stairs","position":"center","uncertain":true}"#)
        precondition(json.hasUsableDescription && json.obstacles.first?.category == .stairs && json.obstacles.first?.identificationUncertain == true)
        let feedback = SpatialFeedbackGenerator().make(multi, assessment: engine.assess(multi))
        precondition(feedback.english.contains("stairs") && feedback.english.contains("pause") && !feedback.english.contains("walk"))
        precondition(feedback.simplifiedChinese.contains("楼梯") && feedback.traditionalChinese.contains("樓梯"))
        let chairFeedback = SpatialFeedbackGenerator().make(chair, assessment: engine.assess(chair))
        precondition(chairFeedback.simplifiedChinese.contains("左侧有一把椅子") && chairFeedback.traditionalChinese.contains("左邊有張櫈") && !chairFeedback.english.contains("pause"))
        let cloud = #"{"riskLevel":"unknown","mainObstacle":{"traditionalChinese":"x","simplifiedChinese":"x","english":"x"},"direction":"unknown","spokenResponse":{"traditionalChinese":"x","simplifiedChinese":"x","english":"x"}}"#
        precondition((try! JSONDecoder().decode(VisionAnalysisResult.self, from: Data(cloud.utf8))).spatialObservation == nil)
        precondition(engine.assess(multi).level == .medium && engine.assess(multi).evidence.contains("center"))
        precondition(engine.assess(possible).level == .unknown)
        precondition(engine.assess(parser.process("")).action == .unknown)
        precondition(engine.assess(parser.process("Stairs may be on the right.")).level == .unknown)
        precondition(parser.process("A chair. On the right there are stairs.").obstacles.map(\.imagePosition) == [.unknown, .right])
        precondition(parser.process("A chair to the left of a table.").obstacles.allSatisfy { $0.imagePosition == .unknown })
        precondition(!parser.process("Walk right.").hasUsableDescription)
        precondition(multi.obstacles.allSatisfy { $0.boundingBox == nil && $0.confidence == nil })
        precondition(!chair.isUncertain && possible.isUncertain)
        precondition(engine.assess(parser.process("There may be a chair on the left and stairs in the center.")).level == .unknown)
        let contradiction = parser.process("Stairs on the left. No stairs are visible.")
        precondition(contradiction.obstacles.first?.identificationUncertain == true && engine.assess(contradiction).level == .unknown)
        precondition(FastVLMCoarseLocalizer(source: .doubao).observe("A chair on the right").obstacles.first?.source == .doubao)
        var run = RecognitionRun()
        let old = run.token
        run.invalidate()
        precondition(!run.accepts(old) && run.accepts(run.token))
        print("Spatial fixtures passed")
    }
    static func jsonPositionTest() -> Bool {
        let observation = FastVLMSceneProcessor.process(#"{"scene":"stairs near a doorway","hazard":"stairs","position":"center","uncertain":true}"#)
        return observation.obstacles.first?.imagePosition == .center
    }
}
