#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DERIVED="$ROOT/.build/DeviceIPA"
OUTPUT="$ROOT/dist"
APP="$DERIVED/Build/Products/Release-iphoneos/BlindAssistAI.app"
MODEL="$ROOT/Vendor/FastVLM/app/FastVLM/model"
for file in config.json model.safetensors tokenizer.json fastvithd.mlpackage; do
    if [[ ! -e "$MODEL/$file" ]]; then
        echo "Missing FastVLM model resource: $MODEL/$file" >&2
        exit 1
    fi
done
mkdir -p "$OUTPUT" "$DERIVED"
xcodebuild -project "$ROOT/BlindAssistAI.xcodeproj" -scheme BlindAssistAI \
    -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
[[ -x "$APP/BlindAssistAI" ]] || { echo 'Missing app executable' >&2; exit 1; }
FRAMEWORK="$APP/Frameworks/FastVLM.framework"
for file in FastVLM config.json model.safetensors model.safetensors.index.json tokenizer.json tokenizer_config.json preprocessor_config.json processor_config.json vocab.json merges.txt fastvithd.mlmodelc/coremldata.bin; do
    [[ -e "$FRAMEWORK/$file" ]] || { echo "Missing bundled resource: $FRAMEWORK/$file" >&2; exit 1; }
done
[[ -f "$APP/mlx-swift_Cmlx.bundle/default.metallib" ]] || { echo 'Missing MLX Metal library' >&2; exit 1; }
lipo -verify_arch arm64 "$APP/BlindAssistAI"
lipo -verify_arch arm64 "$FRAMEWORK/FastVLM"
xcrun vtool -show-build "$APP/BlindAssistAI" | grep -q 'platform IOS'
/usr/libexec/PlistBuddy -c 'Print :NSCameraUsageDescription' "$APP/Info.plist" >/dev/null
STAGING="$(mktemp -d "$DERIVED/ipa.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
mkdir -p "$STAGING/Payload"
ditto "$APP" "$STAGING/Payload/BlindAssistAI.app"
IPA="$OUTPUT/BlindAssistAI-unsigned-$(date +%Y%m%d-%H%M%S).ipa"
ditto -c -k --sequesterRsrc --keepParent "$STAGING/Payload" "$STAGING/package.ipa"
unzip -tq "$STAGING/package.ipa" >/dev/null
mv -n "$STAGING/package.ipa" "$IPA"
[[ ! -f "$STAGING/package.ipa" ]] || { echo "Output already exists: $IPA" >&2; exit 1; }
printf '\nUnsigned IPA: %s\n' "$IPA"
