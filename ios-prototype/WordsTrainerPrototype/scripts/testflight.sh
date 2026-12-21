#!/bin/bash
# Builds AiLang, signs it for the App Store and uploads it to TestFlight, with the version's
# CHANGELOG.md entry as "What to Test".
#
# Before a release: raise MARKETING_VERSION in Config/App.xcconfig and add its CHANGELOG.md entry.
# Needs an "Apple Distribution" certificate in the keychain, Config/Local.xcconfig, and
# scripts/testflight.env (ignored by git) with ASC_KEY_ID and ASC_ISSUER_ID of an App Store
# Connect API key whose file is in ~/.appstoreconnect/private_keys/.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f scripts/testflight.env ] || { echo "scripts/testflight.env is missing"; exit 1; }
set -a; source scripts/testflight.env; set +a

VERSION=$(sed -n 's/^MARKETING_VERSION = //p' Config/App.xcconfig)
[[ "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || {
  echo "MARKETING_VERSION must be MAJOR.MINOR.PATCH, not “$VERSION”"; exit 1; }
BUILD=$(python3 scripts/asc.py next-build "$VERSION")
echo "== AiLang $VERSION (build $BUILD): What to Test =="
python3 scripts/asc.py notes "$VERSION"
python3 scripts/asc.py profile
[ "${1:-}" != "--check" ] || exit 0

ARCHIVE=build/AiLang.xcarchive
APP="$ARCHIVE/Products/Applications/WordsTrainerPrototype.app"
rm -rf "$ARCHIVE" build/export
# Archived unsigned: development signing would need a registered iPhone. The export step signs.
echo "== Archive =="
xcodebuild -project WordsTrainerPrototype.xcodeproj -scheme WordsTrainerPrototype \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build/dd \
  -archivePath "$ARCHIVE" CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGNING_ALLOWED=NO \
  archive > build/archive.log 2>&1 || { grep "error" build/archive.log; exit 1; }
codesign -f -s - "$APP"

echo "== Upload =="
TEAM_ID=$(sed -n 's/^DEVELOPMENT_TEAM = //p' Config/Local.xcconfig)
cp ExportOptions.plist build/ExportOptions.plist
plutil -insert teamID -string "$TEAM_ID" build/ExportOptions.plist
if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath build/export \
  -exportOptionsPlist build/ExportOptions.plist \
  -authenticationKeyPath "${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8}" \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  > build/export.log 2>&1; then
  grep "error" build/export.log; echo "Upload failed; details in build/export.log"; exit 1
fi
echo "Uploaded. Waiting for App Store Connect to list the build, to write What to Test."
python3 scripts/asc.py set-notes "$VERSION" "$BUILD" 25
