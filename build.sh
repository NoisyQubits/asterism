#!/bin/zsh
# Builds a Release (universal) copy of Asterism and installs it to ~/Applications.
#   ./build.sh          build + test + install
#   ./build.sh --no-test
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "Install XcodeGen: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

if [[ "${1:-}" != "--no-test" ]]; then
  xcodebuild -project BankVault.xcodeproj -scheme BankVault -derivedDataPath build/DerivedData -destination "platform=macOS,arch=$(uname -m)" test -quiet
fi

xcodebuild -project BankVault.xcodeproj -scheme BankVault -configuration Release \
  -derivedDataPath build/DerivedData ONLY_ACTIVE_ARCH=NO build -quiet

APP="build/DerivedData/Build/Products/Release/Asterism.app"
codesign --verify --strict "$APP"
mkdir -p ~/Applications
osascript -e 'quit app "Asterism"' 2>/dev/null || true
# Same app under its old name (renamed from Bank Vault): same bundle ID, so it opens the same vault.
osascript -e 'quit app "Bank Vault"' 2>/dev/null || true
rm -rf ~/Applications/"Bank Vault.app"
rm -rf ~/Applications/"Asterism.app"
cp -R "$APP" ~/Applications/
echo "Installed: ~/Applications/Asterism.app ($(lipo -archs "$APP/Contents/MacOS/Asterism"))"
