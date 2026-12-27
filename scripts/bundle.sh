#!/bin/sh
# Builds build/Featherview.app from the SwiftPM executable. Usage: scripts/bundle.sh [debug|release]
# FV_STORE=1: build/store/Featherview.app instead, sandboxed and without Sparkle. It has its own bundle ID, so the
# installed app keeps its settings, file types and permissions.
set -eu
CONFIG="${1:-release}"
cd "$(dirname "$0")/.."
# SwiftPM records the deployment target (14.0) as the SDK; macOS then gives the app the pre-macOS 26
# look. The real SDK version turns on Liquid Glass toolbars and controls; 14 and 15 are unaffected.
SDK="$(xcrun --show-sdk-version)"
LINK="-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker $SDK"
# Releases are universal (Apple Silicon and Intel); debug builds stay native for speed.
[ "$CONFIG" = release ] && LINK="$LINK --arch arm64 --arch x86_64"
[ "${FV_STORE:-}" = 1 ] && LINK="$LINK --scratch-path .build/store"
swift build -c "$CONFIG" --product Featherview $LINK
BINDIR="$(swift build -c "$CONFIG" --show-bin-path $LINK)"
APP=build/Featherview.app
[ "${FV_STORE:-}" = 1 ] && APP=build/store/Featherview.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BINDIR/Featherview" "$APP/Contents/MacOS/Featherview"
# Sparkle (spec "Updates"): its helpers (Autoupdate, Updater.app, XPC services) are signed with the framework.
if [ "${FV_STORE:-}" != 1 ]; then
  ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
  codesign --force --deep --sign - "$APP/Contents/Frameworks/Sparkle.framework"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
STORE_ID=net.mynetx.featherview-sandbox
if [ "${FV_STORE:-}" = 1 ]; then
  plutil -replace CFBundleIdentifier -string "$STORE_ID" "$APP/Contents/Info.plist"
  for key in SUEnableAutomaticChecks SUEnableSystemProfiling SUFeedURL SUPublicEDKey; do
    plutil -remove "$key" "$APP/Contents/Info.plist"
  done
fi
# The copyright year is the build's year (About and Finder's Get Info show it).
plutil -replace NSHumanReadableCopyright -string "© $(date +%Y) Joachim Rütter" "$APP/Contents/Info.plist"
# AppIcon.icns is rendered from AppIcon.svg (rsvg-convert per size, then iconutil).
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Feather.svg "$APP/Contents/Resources/Feather.svg"
# The accent colour (Info.plist NSAccentColorName): feather coral in dark, a darker brown in light.
# DocumentBadge.iconset (UTTypeIconBadgeName of our types) is rendered from Feather.svg (rsvg-convert per size).
xcrun actool Resources/Assets.xcassets --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --output-format human-readable-text --notices --warnings \
  --output-partial-info-plist build/assets-info.plist >/dev/null
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp Resources/Acknowledgements.txt "$APP/Contents/Resources/Acknowledgements.txt"
# Place names for the info panel (scripts/places.sh builds them); the Quick Look extensions never carry them.
if [ -f build/places/places.fvpl ]; then
  cp build/places/places.fvpl "$APP/Contents/Resources/places.fvpl"
else
  echo "warning: no place data; build/places/places.fvpl missing (run scripts/places.sh)" >&2
fi
# The string catalog compiles into one .lproj per language; en.lproj always, so macOS lists English.
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources" \
  --serialization-format binary
# Finder's Kind names (document types, type descriptions) come from InfoPlist.strings in the same .lproj folders.
xcrun xcstringstool compile Resources/InfoPlist.xcstrings --output-directory "$APP/Contents/Resources" \
  --serialization-format binary
mkdir -p "$APP/Contents/Resources/en.lproj"
# Quick Look extensions (Finder thumbnails and previews): each SwiftPM binary wrapped in an .appex
# with the app's version, sandboxed (Quick Look requires it), signed before the app.
appex() {
  swift build -c "$CONFIG" --product "$1" $LINK
  dir="$APP/Contents/PlugIns/$1.appex/Contents"
  mkdir -p "$dir/MacOS"
  cp "$BINDIR/$1" "$dir/MacOS/$1"
  # They never encode: libjxl (several MB) belongs to FeatherviewJXL, which only the app links.
  if nm "$dir/MacOS/$1" | grep -q _JxlEncoderCreate; then echo "error: $1 links libjxl's encoder" >&2; exit 1; fi
  cp "$2" "$dir/Info.plist"
  for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw Resources/Info.plist)" "$dir/Info.plist"
  done
  [ "${FV_STORE:-}" = 1 ] && plutil -replace CFBundleIdentifier -string "$STORE_ID.$1" "$dir/Info.plist"
  codesign --force --sign - --entitlements Resources/QuickLook/QuickLook.entitlements "$APP/Contents/PlugIns/$1.appex"
}
appex FeatherviewThumbnail Resources/QuickLook/Thumbnail-Info.plist
appex FeatherviewPreview Resources/QuickLook/Preview-Info.plist
# A release missing an architecture in any binary would not launch on that Mac.
if [ "$CONFIG" = release ]; then
  find "$APP" -type f -perm -u+x | while read -r bin; do
    file -b "$bin" | grep -q Mach-O || continue
    archs="$(lipo -archs "$bin")"
    case " $archs " in *" arm64 "*) ;; *) echo "error: $bin lacks arm64 ($archs)" >&2; exit 1;; esac
    case " $archs " in *" x86_64 "*) ;; *) echo "error: $bin lacks x86_64 ($archs)" >&2; exit 1;; esac
  done
fi
# Ad-hoc signature: runs on this Mac. Public releases need a Developer ID signature + notarization.
if [ "${FV_STORE:-}" = 1 ]; then
  codesign --force --sign - --entitlements Resources/Store.entitlements "$APP"
else
  codesign --force --sign - "$APP"
fi
echo "$APP"
