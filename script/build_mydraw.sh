#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
editor_dist=ExcalidrawZ/Resources/excalidraw-latest
output="${1:-$PWD/build/MyDraw-macOS-arm64.zip}"
derived="${MYDRAW_DERIVED_DATA:-$PWD/build/DerivedData}"
stage=$(mktemp -d "${TMPDIR:-/tmp}/mydraw-package.XXXXXXXX")
mounted=false

cleanup() {
    if "$mounted"; then
        hdiutil detach "$stage/editor" >/dev/null || return 1
    fi
    find "$stage" -depth -delete
}
trap cleanup EXIT

if [[ ! -r "$editor_dist/index.html" ]]; then
    editor_image="$stage/ExcalidrawZ.2.5.1.dmg"
    curl --fail --location --silent --show-error \
        https://github.com/chocoford/ExcalidrawZ/releases/download/v2.5.1/ExcalidrawZ.2.5.1.dmg \
        --output "$editor_image"
    printf '%s  %s\n' \
        290cbaf9226c94728a6e2d71d201c0e9b0be48d06186dce2c744220aebabeb63 \
        "$editor_image" | shasum -a 256 --check
    mkdir "$stage/editor"
    hdiutil attach -readonly -nobrowse -mountpoint "$stage/editor" "$editor_image" >/dev/null
    mounted=true
    ditto "$stage/editor/ExcalidrawZ.app/Contents/Resources/excalidraw-latest" "$editor_dist"
    hdiutil detach "$stage/editor" >/dev/null
    mounted=false
fi

xcodebuild -project ExcalidrawZ.xcodeproj -scheme ExcalidrawZ -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    -skipPackagePluginValidation CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES build

ditto "$derived/Build/Products/Release/ExcalidrawZ.app" "$stage/MyDraw.app"
bash script/build_mydraw_runner.sh "$stage/MyDraw.app"
# Bilibili's official player needs its own origin to initialize in the iframe.
python3 - "$stage/MyDraw.app/Contents/Resources/excalidraw-latest/assets" <<'PY'
import sys
from pathlib import Path

assets = Path(sys.argv[1])
original = 'n=VD.has(F_(e,VD)||"");let i="generic"'
player = r'/^https:\/\/player\.bilibili\.com\/player\.html(?:[?#]|$)/i'
replacement = f'n=VD.has(F_(e,VD)||"")||{player}.test(e);let i="generic"'
matches = []
for path in assets.glob("index-*.js"):
    source = path.read_text(encoding="utf-8")
    if original in source:
        matches.append((path, source))
if len(matches) != 1 or matches[0][1].count(original) != 1:
    sys.exit("Could not identify the Excalidraw embed sandbox configuration")
path, source = matches[0]
path.write_text(source.replace(original, replacement, 1), encoding="utf-8")
PY
# Xcode generates CFBundleName from the internal product name.
/usr/libexec/PlistBuddy -c 'Set :CFBundleName MyDraw' "$stage/MyDraw.app/Contents/Info.plist"
codesign --force --sign - --preserve-metadata=entitlements,flags,runtime "$stage/MyDraw.app"
codesign --verify --deep --strict "$stage/MyDraw.app"
cp LICENSE "$stage/LICENSE"
mkdir "$stage/Third-Party Licenses"
cp script/excalidraw-web.LICENSE "$stage/Third-Party Licenses/Excalidraw Web.txt"
python3 - "$derived/SourcePackages/checkouts" "$stage/Third-Party Licenses" <<'PY'
import json
import shutil
import sys
from pathlib import Path

lock = Path("ExcalidrawZ.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
checkouts = {path.name.lower(): path for path in Path(sys.argv[1]).iterdir()}
destination = Path(sys.argv[2])
for pin in json.loads(lock.read_text())["pins"]:
    identity = pin["identity"]
    for notice in checkouts[identity].iterdir():
        if notice.is_file() and notice.name.lower().startswith(("license", "copying", "notice")):
            shutil.copyfile(notice, destination / f"{identity}-{notice.name}")
PY
ditto -c -k --keepParent "$stage/MyDraw.app" "$stage/MyDraw.zip"
(cd "$stage" && /usr/bin/zip -qr MyDraw.zip LICENSE "Third-Party Licenses")
mkdir -p "$(dirname "$output")"
mv "$stage/MyDraw.zip" "$output"
printf 'Built %s\n' "$output"
