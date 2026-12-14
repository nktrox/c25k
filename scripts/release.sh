#!/bin/sh
# Archive a Release build of C25K (iPhone + Watch) and send it to TestFlight.
#
#   scripts/release.sh
#
# Version: MARKETING_VERSION in project.yml (bump it, then run xcodegen).
# Build number: the number of commits on HEAD, so every TestFlight build has a
# higher number and can be traced to its commit. That's why the working tree
# must be clean.
#
# Uploads with an App Store Connect API key when there is one:
#   ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8
#   ~/.config/c25k/asc-issuer   (the Issuer ID)
# Otherwise it opens the archive in Xcode's Organizer to upload by hand.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"

if [ -n "$(git status --porcelain)" ]; then
    echo "Commit or stash your changes first: the build number comes from git." >&2
    exit 1
fi

build=$(git rev-list --count HEAD)
version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig 2>/dev/null)
[ -n "$team" ] || { echo "Set DEVELOPMENT_TEAM in Local.xcconfig." >&2; exit 1; }

key=$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -1)
issuer=$(cat "$HOME/.config/c25k/asc-issuer" 2>/dev/null | tr -d '[:space:]')
# With the key, signing works even if this Xcode has no Apple account signed in.
set --
if [ -n "$key" ] && [ -n "$issuer" ]; then
    keyid=$(basename "$key" .p8 | sed 's/^AuthKey_//')
    set -- -authenticationKeyPath "$key" -authenticationKeyID "$keyid" -authenticationKeyIssuerID "$issuer"
fi

archive="$HOME/Library/Developer/Xcode/Archives/$(date +%F)/C25K $version ($build).xcarchive"
existing=$(ls -d "$HOME"/Library/Developer/Xcode/Archives/*/"C25K $version ($build).xcarchive" 2>/dev/null | head -1)
if [ -n "$existing" ]; then
    # Same commit as before: upload that archive again (say, after a failed upload).
    # App Store Connect refuses a build number it already has.
    archive="$existing"
    echo "Using the existing archive of C25K $version ($build)."
else
    echo "Archiving C25K $version ($build) from $(git rev-parse --short HEAD)…"
    xcodebuild -project C25K.xcodeproj -scheme C25K -configuration Release \
        -destination 'generic/platform=iOS' -archivePath "$archive" \
        CURRENT_PROJECT_VERSION="$build" -allowProvisioningUpdates "$@" archive -quiet
fi

if [ -z "$key" ] || [ -z "$issuer" ]; then
    echo "No App Store Connect API key, so upload it from the Organizer:"
    echo "  select \"C25K $version ($build)\" › Distribute App › App Store Connect › Upload."
    echo "  Untick \"Manage version and build number\" so it keeps build $build."
    open -a "$(dirname "$(dirname "$DEVELOPER_DIR")")" "$archive"
    exit 0
fi

opts=$(mktemp -d)
cat > "$opts/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>$team</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF
echo "Uploading to TestFlight…"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$opts/ExportOptions.plist" \
    -exportPath "$opts/export" -allowProvisioningUpdates "$@"
rm -rf "$opts"
echo "Uploaded C25K $version ($build). TestFlight shows it once processing finishes."
