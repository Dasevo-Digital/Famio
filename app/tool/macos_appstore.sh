#!/bin/sh
# Builds Famio for the Mac App Store: an archive and an installer package
# signed for App Store Connect. Nothing is uploaded; that stays a step of
# its own (Xcode → Window → Organizer, or Transporter).
#
#   app/tool/macos_appstore.sh [build number] [output folder]
#
# The Mac app shares the App Store entry of iPhone and iPad (Universal
# Purchase): it gets their bundle id from ios/Flutter/AppInfo.xcconfig. The
# Famio from the release page keeps its own id (macos/Runner/Configs/
# AppInfo.xcconfig), its own data and its own keychain entry, so both can
# sit on one Mac.
#
# The build number (CFBundleVersion) defaults to the one in pubspec.yaml;
# App Store Connect counts it per platform, so the Mac may reuse the
# iPhone's.
#
# Needs the team of the Apple developer account in
# macos/Runner/Configs/Signing.xcconfig (DEVELOPMENT_TEAM = …, not in the
# repository) and Xcode signed in to that account for the export (App Store
# profile and certificates). The build is the store variant (FAMIO_STORE:
# no tip link, no hints at other platforms, no self-update) and is made
# from the project as committed: local changes to the Xcode project are
# refused, so what is uploaded is what the repository holds.
set -eu

cd "$(dirname "$0")/.."
signing=macos/Runner/Configs/Signing.xcconfig
team=$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*\([A-Z0-9]*\).*/\1/p' \
  "$signing" 2> /dev/null | head -1)
if [ -z "$team" ]; then
  echo "In $signing fehlt DEVELOPMENT_TEAM = <Team-ID>." >&2
  exit 2
fi
if ! git diff --quiet -- macos/Runner.xcodeproj macos/Runner ios/Flutter/AppInfo.xcconfig; then
  echo "Das Xcode-Projekt für macOS hat lokale Änderungen. Bitte vorher beiseitelegen:" >&2
  echo "  git stash push -- app/macos" >&2
  exit 2
fi
id=$(sed -n 's/^FAMIO_BUNDLE_ID[[:space:]]*=[[:space:]]*\([A-Za-z0-9.-]*\).*/\1/p' \
  ios/Flutter/AppInfo.xcconfig)
if [ -z "$id" ]; then
  echo "In ios/Flutter/AppInfo.xcconfig fehlt FAMIO_BUNDLE_ID." >&2
  exit 2
fi

version=$(sed -n 's/^version: *\([0-9.]*\)+\([0-9]*\).*/\1/p' pubspec.yaml)
build=${1:-$(sed -n 's/^version: *[0-9.]*+\([0-9]*\).*/\1/p' pubspec.yaml)}
case $build in
  *[!0-9.]* | .* | *. | *..*)
    echo "Ungültige Build-Nummer: $build" >&2
    exit 2
    ;;
esac
out=${2:-"$HOME/Desktop/Famio-MacAppStore-v$version-$build"}
if [ -e "$out" ]; then
  echo "$out gibt es schon." >&2
  exit 2
fi
mkdir -p "$out"
log="$out/build.log"
# The archive holds a Famio.app: in a *.noindex folder Spotlight does not
# offer it next to the installed Famio.
archive="$out/archiv.noindex/Famio.xcarchive"

echo "Famio $version ($build) für den Mac App Store …"
flutter build macos --release --config-only --dart-define=FAMIO_STORE=true \
  --build-number="$build" > "$log" 2>&1

cat > "$out/ExportOptions.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>export</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$team</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
EOF

(
  cd macos
  xcodebuild -workspace Runner.xcworkspace -scheme Runner \
    -configuration Release -destination generic/platform=macOS \
    -archivePath "$archive" FAMIO_BUNDLE_ID="$id" archive
) >> "$log" 2>&1 || {
  echo "Archiv fehlgeschlagen, siehe $log" >&2
  exit 1
}

# Checks the app before the export: what the store gets is this app,
# signed anew.
app="$archive/Products/Applications/Famio.app"
plist="$app/Contents/Info.plist"
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2> /dev/null || true; }
echo "Bundle-ID: $(get CFBundleIdentifier)"
echo "Version:   $(get CFBundleShortVersionString) ($(get CFBundleVersion))"
echo "Mindestens macOS $(get LSMinimumSystemVersion)"
fail() {
  echo "Fehler: $1" >&2
  exit 1
}
[ "$(get CFBundleIdentifier)" = "$id" ] || fail "Die Bundle-ID ist nicht $id."
[ "$(get CFBundleShortVersionString)" = "$version" ] || fail "Die Version ist nicht $version."
[ "$(get CFBundleVersion)" = "$build" ] || fail "Die Build-Nummer ist nicht $build."
[ "$(get LSApplicationCategoryType)" = public.app-category.productivity ] ||
  fail "LSApplicationCategoryType fehlt in der Info.plist."
[ "$(get ITSAppUsesNonExemptEncryption)" = false ] ||
  fail "ITSAppUsesNonExemptEncryption fehlt in der Info.plist."
[ -f "$app/Contents/Resources/PrivacyInfo.xcprivacy" ] ||
  fail "PrivacyInfo.xcprivacy fehlt im Paket."
lipo -archs "$app/Contents/MacOS/Famio" | grep -q x86_64 &&
  lipo -archs "$app/Contents/MacOS/Famio" | grep -q arm64 ||
  fail "Famio läuft nicht auf Apple-Chips und Intel-Macs."
# The program must not name the home folder of the Mac it was built on
# (compiled-in source paths with the account name).
if grep -r -a -l -E "/Users/$(id -un)([/]|$)" "$app" > /dev/null 2>&1; then
  fail "Das Paket enthält Pfade aus $HOME."
fi

if ! (
  cd macos
  xcodebuild -exportArchive -archivePath "$archive" \
    -exportPath "$out" -exportOptionsPlist "$out/ExportOptions.plist" \
    -allowProvisioningUpdates
) >> "$log" 2>&1; then
  echo "Export für App Store Connect fehlgeschlagen, siehe $log." >&2
  echo "Ist Xcode beim Apple-Entwicklerkonto angemeldet (Einstellungen → Accounts)?" >&2
  echo "Das Archiv bleibt: $archive" >&2
  exit 1
fi

pkg=$(ls "$out"/*.pkg 2> /dev/null | head -1)
[ -n "$pkg" ] || fail "Der Export hat kein Installationspaket erzeugt."
pkgutil --check-signature "$pkg" | grep -q "3rd Party Mac Developer Installer\|Mac Installer Distribution" ||
  fail "Das Paket ist nicht für den Mac App Store signiert."
check=$(mktemp -d)
trap 'rm -rf "$check"' EXIT
pkgutil --expand-full "$pkg" "$check/pkg"
signed=$(find "$check/pkg" -name Famio.app -type d | head -1)
[ -n "$signed" ] || fail "Im Paket fehlt Famio.app."
# PlistBuddy, not plutil -extract: plutil reads the dots in
# com.apple.security.… as a key path.
codesign -d --entitlements - --xml "$signed" > "$check/entitlements.plist" 2> /dev/null || true
entitlement() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$check/entitlements.plist" 2> /dev/null || true
}
[ "$(entitlement com.apple.security.app-sandbox)" = true ] ||
  fail "Famio läuft nicht in der App-Sandbox."
if [ "$(entitlement get-task-allow)" = true ]; then
  fail "Famio ist für die Entwicklung signiert (get-task-allow)."
fi
[ -f "$signed/Contents/embedded.provisionprofile" ] ||
  fail "Das App-Store-Profil fehlt im Paket."
if security cms -D -i "$signed/Contents/embedded.provisionprofile" 2> /dev/null |
  grep -q ProvisionedDevices; then
  fail "Das Profil nennt einzelne Macs, es ist kein App-Store-Profil."
fi
echo "Fertig: $pkg"
echo "Hochladen: das Archiv in Xcode öffnen (Organizer → Distribute App)"
echo "oder das Paket mit Transporter."
