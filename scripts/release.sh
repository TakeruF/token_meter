#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ARCHIVE_PATH="$ROOT_DIR/build/TokenMeter.xcarchive"
EXPORT_PATH="$ROOT_DIR/build/export"
NOTARIZED_PATH="$ROOT_DIR/build/notarized"
SPARKLE_KEY_ACCOUNT="com.tokenmeter.app"
RELEASES_URL="https://github.com/TakeruF/token_meter/releases"

cd "$ROOT_DIR"

prepare_release() {
    xcodegen generate
    swift test --package-path TokenMeterCore

    rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH" "$ROOT_DIR/build/notarize-upload"
    xcodebuild archive \
        -project TokenMeter.xcodeproj \
        -scheme TokenMeter \
        -configuration Release \
        -destination 'generic/platform=macOS' \
        -archivePath "$ARCHIVE_PATH" \
        -allowProvisioningUpdates

    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_PATH" \
        -exportPath "$EXPORT_PATH" \
        -exportOptionsPlist Config/ExportOptions-DeveloperID.plist \
        -allowProvisioningUpdates

    codesign --verify --deep --strict --verbose=2 "$EXPORT_PATH/TokenMeter.app"

    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_PATH" \
        -exportPath "$ROOT_DIR/build/notarize-upload" \
        -exportOptionsPlist Config/ExportOptions-Notarize.plist \
        -allowProvisioningUpdates

    echo "Notarization was submitted. Run '$0 finish' after Apple accepts it."
}

find_sparkle_tool() {
    local tool_name="$1"
    local framework_plist="$ARCHIVE_PATH/Products/Applications/TokenMeter.app/Contents/Frameworks/Sparkle.framework/Resources/Info.plist"
    local expected_version
    expected_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$framework_plist")"
    local -a candidates
    local tool
    local artifact_plist
    local tool_version

    if [[ -n "${SPARKLE_BIN_DIR:-}" ]]; then
        candidates=("$SPARKLE_BIN_DIR/$tool_name")
    else
        candidates=("${(@f)$(find "$ROOT_DIR/build" "$HOME/Library/Developer/Xcode/DerivedData" \
            -path "*/SourcePackages/artifacts/sparkle/Sparkle/bin/$tool_name" \
            -type f -print 2>/dev/null)}")
    fi

    for tool in "${candidates[@]}"; do
        [[ -x "$tool" ]] || continue
        artifact_plist="${tool:h:h}/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework/Resources/Info.plist"
        tool_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$artifact_plist" 2>/dev/null)" || continue
        if [[ "$tool_version" == "$expected_version" ]]; then
            echo "$tool"
            return
        fi
    done

    echo "Sparkle $expected_version tool '$tool_name' was not found. Resolve the matching package or set SPARKLE_BIN_DIR to its bin directory." >&2
    return 1
}

generate_update_feed() {
    local zip_path="$1"
    local version="$2"
    local updates_dir="$ROOT_DIR/build/updates"
    local release_notes_path="$ROOT_DIR/docs/release-notes/v$version.html"
    local generate_appcast
    local generate_keys
    local key_dir
    local key_file

    if [[ ! -f "$release_notes_path" ]] || rg -qi '<script[[:space:]>]' "$release_notes_path"; then
        echo "A self-contained static release-notes page is required: $release_notes_path" >&2
        return 1
    fi

    generate_appcast="$(find_sparkle_tool generate_appcast)"
    generate_keys="$(find_sparkle_tool generate_keys)"
    key_dir="$(mktemp -d "${TMPDIR:-/tmp}/tokenmeter-sparkle-key.XXXXXX")"
    key_file="$key_dir/private-key"

    mkdir -p "$updates_dir"
    cp "$zip_path" "$updates_dir/"
    cp "$ROOT_DIR/appcast.xml" "$updates_dir/appcast.xml"

    # generate_appcast may wait for a Keychain UI prompt when invoked directly.
    # Export the key with Sparkle's own tool, use it only for this signing step,
    # and remove the permission-restricted temporary directory even on failure.
    {
        umask 077
        "$generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -x "$key_file" >/dev/null
        "$generate_appcast" \
            --ed-key-file "$key_file" \
            --download-url-prefix "$RELEASES_URL/download/v$version/" \
            --link "$RELEASES_URL/tag/v$version" \
            --maximum-versions 5 \
            "$updates_dir"

        # generate_appcast applies the newest download prefix to every retained
        # archive. Point each full ZIP back to the release matching its version.
        sed -E -i '' \
            's#(releases/download/)v[^/]+/(TokenMeter-([0-9]+\.[0-9]+\.[0-9]+)\.zip)#\1v\3/\2#g' \
            "$updates_dir/appcast.xml"

        # Sparkle downloads this document and converts its HTML to attributed
        # text; it does not execute JavaScript. Therefore this must point at a
        # self-contained, static page rather than the interactive public view.
        # The generator drops custom releaseNotesLink entries on retained items.
        # Restore every available static page, including older published versions.
        sed -E -i '' '/<sparkle:releaseNotesLink>/d' "$updates_dir/appcast.xml"
        local notes_file notes_version
        for notes_file in "$ROOT_DIR"/docs/release-notes/v*.html; do
            notes_version="${notes_file:t:r}"
            notes_version="${notes_version#v}"
            sed -E -i '' \
            "/<item>/,/<\\/item>/ {
/<sparkle:shortVersionString>${notes_version}<\\/sparkle:shortVersionString>/a\\
            <sparkle:releaseNotesLink>https://takeruf.github.io/token_meter/release-notes/v${notes_version}.html</sparkle:releaseNotesLink>
}" \
            "$updates_dir/appcast.xml"
        done
    } always {
        rm -rf "$key_dir"
    }

    cp "$updates_dir/appcast.xml" "$ROOT_DIR/appcast.xml"
    echo "Updated feed: $ROOT_DIR/appcast.xml"
}

finish_release() {
    rm -rf "$NOTARIZED_PATH"
    xcodebuild -exportNotarizedApp \
        -archivePath "$ARCHIVE_PATH" \
        -exportPath "$NOTARIZED_PATH"

    local app="$NOTARIZED_PATH/TokenMeter.app"
    local version
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
    local zip_path="$ROOT_DIR/build/TokenMeter-$version.zip"

    codesign --verify --deep --strict --verbose=2 "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=4 "$app"

    rm -f "$zip_path"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$zip_path"
    generate_update_feed "$zip_path" "$version"
    shasum -a 256 "$zip_path"
    echo "Release artifact: $zip_path"
    echo "Next: publish GitHub tag v$version with this ZIP, then commit and push appcast.xml."
}

case "${1:-}" in
    prepare)
        prepare_release
        ;;
    finish)
        finish_release
        ;;
    *)
        echo "Usage: $0 prepare|finish" >&2
        exit 64
        ;;
esac
