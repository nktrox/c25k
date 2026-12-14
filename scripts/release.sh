#!/bin/sh
# Archive a Release build of C25K (iPhone + Watch) and send it to TestFlight.
#
#   scripts/release.sh
#
# Version: MARKETING_VERSION in project.yml (bump it, then run xcodegen).
# Build number: the number of commits on HEAD, so every TestFlight build has a
# higher number and can be traced to its commit. That's why the working tree
# must be clean.
# Tags: each successful upload is tagged v<version>-<build> (say v1.1-31) and
# the tag is pushed, so every TestFlight build points at its exact commit. Before
# archiving, the script stops unless the build number is higher than every
# v*-* tag, which catches a rewritten main or a release from a shorter branch.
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

if [ "$(git rev-parse --is-shallow-repository)" = true ]; then
    echo "This is a shallow clone, so the commit count is wrong. Run: git fetch --unshallow" >&2
    exit 1
fi

build=$(git rev-list --count HEAD)
version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
tag="v$version-$build"

# Compare with the builds already uploaded, as recorded by their tags.
git fetch --quiet --tags origin 2>/dev/null || echo "Couldn't fetch tags from origin; checking local tags only." >&2
if git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
    if [ "$(git rev-parse "$tag^{commit}")" = "$(git rev-parse HEAD)" ]; then
        echo "$tag is already uploaded from this commit. Commit something new to release again." >&2
    else
        echo "$tag already exists on another commit ($(git rev-parse --short "$tag^{commit}")). Was main rewritten?" >&2
    fi
    exit 1
fi
last=$(git tag -l 'v*-*' | sed 's/.*-//' | grep -E '^[0-9]+$' | sort -n | tail -1)
if [ -n "$last" ] && [ "$build" -le "$last" ]; then
    echo "Build $build isn't higher than the last uploaded build, $last ($(git tag -l "v*-$last" | head -1))." >&2
    echo "App Store Connect would refuse it. Release from main, and don't rewrite its history." >&2
    exit 1
fi
team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Local.xcconfig 2>/dev/null || true)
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
    echo "Once it has uploaded, tag it:"
    echo "  git tag -a $tag -m \"C25K $version ($build)\" && git push origin $tag"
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

# The upload has worked, so don't stop here if tagging fails: say how to finish.
if ! git tag -a "$tag" -m "C25K $version ($build)"; then
    echo "Couldn't create the tag. Run: git tag -a $tag -m \"C25K $version ($build)\" && git push origin $tag" >&2
elif git push --quiet origin "$tag"; then
    echo "Tagged $tag and pushed the tag."
else
    echo "Tagged $tag, but couldn't push it. Run: git push origin $tag" >&2
fi
