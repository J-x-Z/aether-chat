#!/bin/zsh
# Build the Mac app in build/. All intermediate files stay
# outside the application bundle and are discarded after a successful build.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.local/bin:$PATH"
compiler="$(command -v aethc)"
"$compiler" -V
scratch="$(mktemp -d "$TMPDIR/aether-chat.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export MACOSX_DEPLOYMENT_TARGET=14.0
"$compiler" build src/main.aeth --emit-obj -O 2 -o "$scratch/chat.o"
if [[ "$#" -gt 0 && "$1" == "--test" ]]; then
    xcrun clang -Wall -O2 -fobjc-arc -Imac tests/Offline.m "$scratch/chat.o" -framework Foundation -o "$scratch/offline"
    "$scratch/offline"
    xcrun clang -Wall -O1 -fobjc-arc -DAC_OFFLINE_TEST=1 -Imac tests/ToolFlow.m mac/MacShell.m mac/Resources.m mac/ToolPanels.m mac/ToolResults.m \
        -framework Cocoa -framework ImageIO -framework UniformTypeIdentifiers -o "$scratch/tool-flow"
    AC_TEST_FOLDER="$scratch/tool-fixtures" "$scratch/tool-flow"
    xcrun clang -Wall -O1 -fobjc-arc -DAC_OFFLINE_TEST=1 -Imac tests/LocalShell.m mac/{MacShell,LocalTurn,Resources,ToolPanels,ToolResults}.m \
        -framework Cocoa -framework ImageIO -framework UniformTypeIdentifiers -o "$scratch/local-shell"
    AC_TEST_FOLDER="$scratch" "$scratch/local-shell"
    # Supply a private storage root and an NSURLProtocol fixture in test builds only.
    xcrun clang -Wall -O1 -fobjc-arc -DAC_OFFLINE_TEST=1 -Imac tests/MockNetwork.m mac/Shell.m mac/History.m mac/Toolchain.m \
        mac/MCP.m mac/MacShell.m mac/LocalTurn.m mac/Transport.m mac/Resources.m mac/ToolPanels.m mac/ToolResults.m "$scratch/chat.o" -framework Cocoa -framework WebKit -framework Security -framework ImageIO -framework UniformTypeIdentifiers -o "$scratch/test-server"
    AC_TEST_FOLDER="$scratch/jobs" python3 -B tests/Bridge.py "$scratch/test-server" "$scratch/jobs"
    exit 0
fi
bundle="$scratch/Aether Chat.app"
resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources/ui"
cp mac/Info.plist "$bundle/Contents/Info.plist"
cp ui/{agent.css,agent.js,chat.css,chat.js,format.js,index.html,mark-night.svg,sky.js,tools.css,tools.js} "$resources/ui/"
mkdir -p "$resources/Licenses"
cp LICENSE "$resources/Licenses/Aether-Chat-MIT.txt"
cp licenses/AetherLang-Apache-2.0.txt "$resources/Licenses/"
cp skills/cocoa-way/SKILL.md "$resources/cocoa-way.md"
xcrun clang -Wall -O2 -fobjc-arc mac/*.m "$scratch/chat.o" -framework Cocoa -framework WebKit -framework Security -framework ImageIO -framework UniformTypeIdentifiers \
    -o "$bundle/Contents/MacOS/AetherChat"
# macOS artwork has an inset relative to the 1024-point icon canvas.
mkdir "$scratch/AppIcon.iconset"
sed 's/viewBox="0 0 256 256" width="256" height="256"/viewBox="-25 -25 306 306" width="1024" height="1024"/' ui/mark-night.svg > "$scratch/icon.svg"
sips -s format png "$scratch/icon.svg" --out "$scratch/master.png" >/dev/null
for size in 16 32 128 256 512; do
    name="$scratch/AppIcon.iconset/icon_"$size"x"$size
    sips -z "$size" "$size" "$scratch/master.png" --out "$name.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" "$scratch/master.png" --out "$name@2x.png" >/dev/null
done
iconutil -c icns "$scratch/AppIcon.iconset" -o "$resources/AppIcon.icns"
plutil -lint "$bundle/Contents/Info.plist"
chmod -R u=rwX,go=rX "$bundle"
codesign --force --sign - --options runtime --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
mkdir -p build
dest="$PWD/build/Aether Chat.app"
if [[ -e "$dest" ]]; then
    if [[ ! -f "$dest/Contents/Info.plist" ]] || [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dest/Contents/Info.plist")" != "local.aetherlang.AetherChat" ]]; then
        echo "目标位置已有其他应用，未覆盖。" >&2
        exit 1
    fi
    mv "$dest" "$scratch/previous.app"
fi
if ! mv "$bundle" "$dest"; then
    if [[ -d "$scratch/previous.app" ]]; then mv "$scratch/previous.app" "$dest"; fi
    exit 1
fi
echo "已生成 $dest"
