#!/bin/zsh
# Build oMLX Bar.app with its widget through Xcode and, with --install, put it in /Applications (on this Mac, or on
# INSTALL_HOST over SSH), register the widget and relaunch the app. --release makes a zip to publish, always ad-hoc
# signed: a development certificate names its owner and only runs on their Macs. Settings: local.env (see local.env.example).
set -euo pipefail
cd "${0:A:h}"
set -a
DEVELOPMENT_TEAM= INSTALL_HOST=
[[ -f local.env ]] && source ./local.env
set +a
[[ "${1:-}" == "--release" ]] && DEVELOPMENT_TEAM=

command -v xcodegen >/dev/null || { echo "xcodegen is missing: brew install xcodegen" >&2; exit 1 }
xcodegen -q
signing=(-allowProvisioningUpdates)
[[ -n "$DEVELOPMENT_TEAM" ]] || signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
# A fresh build number each time: chronod skips re-reading an extension whose version is "Unchanged".
xcodebuild -quiet -project OMLXBar.xcodeproj -scheme OMLXBar -configuration Release -derivedDataPath build/dd \
  $signing CURRENT_PROJECT_VERSION=$(date +%Y%m%d%H%M) build

APP="build/dd/Build/Products/Release/oMLX Bar.app"
"$APP/Contents/MacOS/OMLXBar" --self-check
codesign --verify --strict --deep "$APP"
echo "built $APP"

if [[ "${1:-}" == "--release" ]]; then
  ZIP="build/oMLX-Bar-$(defaults read "$PWD/$APP/Contents/Info" CFBundleShortVersionString).zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  shasum -a 256 "$ZIP"
fi

if [[ "${1:-}" == "--install" ]]; then
  on_target() { if [[ -n "$INSTALL_HOST" ]]; then ssh "$INSTALL_HOST" "$1"; else /bin/zsh -c "$1"; fi }
  on_target 'pkill -x OMLXBar || true; pkill -x OMLXWidget || true; rm -rf /Applications/oMLX\ Bar.app'
  tar -C "${APP:h}" -cf - "oMLX Bar.app" | on_target "tar -C /Applications -xf -"
  on_target 'LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    $LSR -f /Applications/oMLX\ Bar.app
    pluginkit -a /Applications/oMLX\ Bar.app/Contents/PlugIns/OMLXWidget.appex
    open /Applications/oMLX\ Bar.app'
  echo "installed on ${INSTALL_HOST:-this Mac}"
fi
