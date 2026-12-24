# Spatial awareness: Sprint 2

FastVLM remains inside the existing framework bridge. Its English natural-language response is processed as a scene description, with the previous four-field JSON format accepted for compatibility. The original description is retained, including when extraction fails. Prompt echoes are rejected; malformed JSON and explicit safety or navigation claims are retained for diagnosis but do not provide object evidence. The debug panel records the full raw output, input SHA256, frame count, repeated frame/output, description validity, extracted observations, uncertainty, risk evidence, action, generated multilingual messages and latency. Debug output may contain private scene information.

The adapter is a conservative English text parser, not an object detector. It recognizes chairs, stairs/steps, vehicles/cars, tables, people, drops and generic obstacles, with left, center/middle and right image positions. It handles simple conjunctions, negation, uncertain language, repeated object mentions and “one on each side”. It does not create boxes, confidence or distances. Parsing cannot reliably handle all grammar, pronouns, complex negation, contradictory descriptions, unsupported synonyms, positions before the object, or general counting. Ambiguous positions are unknown. A model description and its positions are unverified even when text extraction succeeds.

Rules give stairs and drops priority for a provisional stop-and-check message, other described objects a caution message, and missing recognized objects a request for more information. An affirmative description of stairs, a step or a drop with an explicit image position earns provisional medium risk because it describes a change in footing. A hedged, contradicted or unlocated mention keeps risk unknown. A single image does not establish proximity. The center of the image is not a walking direction. Feedback is generated in English, simplified Chinese and conversational Cantonese; the English model text is explicitly labeled as original output in Chinese. No local model classification triggers strong danger haptics. The cloud response schema is unchanged.

Continuous mode uses the existing camera session, requests one new frame at a time, checks run IDs and cancellation before publishing results, and suppresses equivalent announcements. The local service rejects overlapping calls while a cancelled inference finishes; depending on the framework's cancellation behavior a new request may need to be retried. Continuous camera behavior, cancellation timing, model quality and speech require device validation.

No working Core ML or YOLO detector is present in this checkout. A later detector needs a licensed, verified on-device model, an image-based adapter, explicit source and confidence semantics, properly transformed image-normalized boxes accounting for camera orientation, measured performance and calibration across relevant scenes, and handling of false negatives and conflicting evidence. Do not equate these requirements with verified navigation; route guidance requires a separately validated navigation system.

Run the Foundation-only fixtures from the repository root:

```sh
swiftc BlindAssistAI/Models/AppLanguage.swift BlindAssistAI/Models/LocalizedText.swift BlindAssistAI/Models/RiskLevel.swift BlindAssistAI/Models/VisionAnalysisResult.swift BlindAssistAI/Models/SpatialObservation.swift BlindAssistAI/Services/SpatialRiskAssessmentEngine.swift BlindAssistAI/FastVLMStudent/FastVLMStructuredOutput.swift Tests/SpatialFixtures.swift -o /tmp/blindassist-spatial-fixtures && /tmp/blindassist-spatial-fixtures
```

The app now references `Vendor/FastVLM/app/FastVLM.xcodeproj` by relative path. The framework source is from Apple's `ml-fastvlm` commit `6f7b13179bbc81e6aa7d921bc7c6335c43904778`, with the repository's `BlindAssistFastVLMBridge.swift` included in the framework. Apple software and model license files are in `Vendor/FastVLM`. The existing MLX package versions remain pinned. The downloaded 0.5B model is excluded from Git because of its size; a fresh checkout requires the official model download. With `wget` installed, run from the repository root:

```sh
Vendor/FastVLM/app/get_pretrained_mlx_model.sh --model 0.5b --dest Vendor/FastVLM/app/FastVLM/model
```

The script asks before clearing an existing model directory. Xcode also requires its Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`). Keep MLX inference in the framework; a successful simulator build does not validate inference or safety on an iPhone.

Build from the repository root with DerivedData on the same volume as the model. On this Mac Core ML returned error 513 with build products under /private/tmp on another volume. Compiling the same workspace model into .build succeeded.

```sh
xcodebuild -project BlindAssistAI.xcodeproj -scheme BlindAssistAI -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/Simulator ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

Camera frames, permission callbacks, and configuration errors carry a session token. Stopping or restarting invalidates that token before results can be presented. The debug log records the selected TTS request and the post-inference processing time. Physical camera, haptics and on-device inference still need an iPhone test.
