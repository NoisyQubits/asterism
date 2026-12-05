#!/bin/zsh
# Builds a Release (universal) copy of Asterism and installs it to ~/Applications.
#   ./build.sh          build + test + install
#   ./build.sh --no-test
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen"; exit 1; }
command -v xcodebuild >/dev/null && xcodebuild -checkFirstLaunchStatus 2>/dev/null || {
  echo "Xcode isn't fully set up. Run once, then retry:"
  echo "  sudo xcode-select -s /Applications/Xcode.app"
  echo "  sudo xcodebuild -license accept && sudo xcodebuild -runFirstLaunch"
  exit 1
}
xcodegen generate --quiet

# Build products go outside the repo: if the checkout sits in ~/Desktop or ~/Documents, macOS
# privacy protection stops Xcode's asset-catalog helper writing there ("Operation not permitted").
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Asterism-build"

# Sign with an Apple Development certificate for the project's team when this Mac has one;
# otherwise sign ad hoc, which keeps the sandbox entitlements and runs on the Mac that built it.
TEAM=$(awk '/DEVELOPMENT_TEAM:/ {print $2; exit}' project.yml)
has_team_cert() {
  security find-certificate -a -c "Apple Development" -p 2>/dev/null |
    awk '/BEGIN CERT/ {c=""} {c = c $0 "\n"} /END CERT/ {cmd="openssl x509 -noout -subject"; printf "%s", c | cmd; close(cmd)}' |
    grep -q "OU *= *$TEAM"
}
SIGNING=()
if [[ -z "$TEAM" ]] || ! has_team_cert; then
  echo "No Apple Development certificate for team ${TEAM:-?}: signing ad hoc."
  SIGNING=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual)
fi

if [[ "${1:-}" != "--no-test" ]]; then
  xcodebuild -project BankVault.xcodeproj -scheme BankVault -derivedDataPath "$DERIVED" \
    -destination "platform=macOS,arch=$(uname -m)" "${SIGNING[@]}" test -quiet
fi

xcodebuild -project BankVault.xcodeproj -scheme BankVault -configuration Release \
  -derivedDataPath "$DERIVED" -destination "generic/platform=macOS" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO "${SIGNING[@]}" build -quiet  # no get-task-allow: no debugger attach

APP="$DERIVED/Build/Products/Release/Asterism.app"
codesign --verify --strict "$APP"
mkdir -p ~/Applications
osascript -e 'quit app "Asterism"' 2>/dev/null || true
# Same app under its old name (renamed from Bank Vault): same bundle ID, so it opens the same vault.
osascript -e 'quit app "Bank Vault"' 2>/dev/null || true
rm -rf ~/Applications/"Bank Vault.app"
rm -rf ~/Applications/"Asterism.app"
cp -R "$APP" ~/Applications/
echo "Installed: ~/Applications/Asterism.app ($(lipo -archs "$APP/Contents/MacOS/Asterism"))"
