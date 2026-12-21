#!/bin/bash
set -euo pipefail
umask 022

name=${1:?Missing app bundle name}
archive=Token-Bullshit-Tracker-macOS-universal.zip
stage=$(mktemp -d build/package.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/$name"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"

# Assemble only the distribution files. Local builds can contain private exports.
mkdir -p "$bin" "$resources"
plutil -lint src/Info.plist
cp -X src/Info.plist "$app/Contents/"
cp -X build/Icon.icns assets/OpenAI-Blossom-White.svg LICENSE "$resources/"
cp -X build/Icon.iconset/icon_128x128.png "$resources/TrackerLogo.png"
cp -X vendor/yyjson/LICENSE "$resources/yyjson-LICENSE"
for tool in Tracker tbt; do
    install -m 755 "build/universal/$tool" "$bin/$tool"
    xcrun lipo "$bin/$tool" -verify_arch arm64 x86_64
    if LC_ALL=C grep -aFq "$HOME/" "$bin/$tool"; then
        echo "Local home path found in $tool" >&2
        exit 1
    fi
done

codesign --force --sign - --options runtime --timestamp=none \
    --identifier io.github.token-bullshit-tracker.tbt "$bin/tbt"
codesign --force --sign - --options runtime --timestamp=none "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/$archive"

# Verify what a user will extract, including the nested terminal executable.
ditto -x -k "$stage/$archive" "$stage/check"
codesign --verify --deep --strict --all-architectures "$stage/check/$name"
cli="$stage/check/$name/Contents/MacOS/tbt"
"$cli" --help | grep -q -- --tui
version=$(plutil -extract CFBundleShortVersionString raw -o - src/Info.plist)
build=$(plutil -extract CFBundleVersion raw -o - src/Info.plist)
test "$("$cli" --version)" = "Token BS Tracker $version (build $build)"
cmp vendor/yyjson/LICENSE "$stage/check/$name/Contents/Resources/yyjson-LICENSE"
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
mkdir -p build/release
mv "$stage/$archive" "$stage/$archive.sha256" build/release/
(cd build/release && shasum -a 256 -c "$archive.sha256")
