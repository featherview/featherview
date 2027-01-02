#!/bin/sh
# Builds the app from the SwiftPM executables. Usage: scripts/bundle.sh [debug|release] [edition|all]
# An edition is a file in Resources/Editions (direct, the default: build/Featherview.app; store: build/store/Featherview.app)
# with its bundle ID, executable and entitlements. Shared code compiles once for all.
set -eu
CONFIG="${1:-release}"
cd "$(dirname "$0")/.."
EDITIONS="${2:-direct}"
[ "$EDITIONS" = all ] && EDITIONS="$(cd Resources/Editions && ls ./*.conf | sed 's,^\./,,; s,\.conf$,,')"
# SwiftPM records the deployment target (14.0) as the SDK; macOS then gives the app the pre-macOS 26
# look. The real SDK version turns on Liquid Glass toolbars and controls; 14 and 15 are unaffected.
SDK="$(xcrun --show-sdk-version)"
LINK="-Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker $SDK"
# Releases are universal (Apple Silicon and Intel); debug builds stay native for speed.
[ "$CONFIG" = release ] && LINK="$LINK --arch arm64 --arch x86_64"
BINDIR="$(swift build -c "$CONFIG" --show-bin-path $LINK)"

# Quick Look extensions (Finder thumbnails and previews): each SwiftPM binary wrapped in an .appex
# with the app's version, sandboxed (Quick Look requires it), signed before the app.
# Signs with the edition's certificate; the hardened runtime and Apple's timestamp are what notarization asks for.
# An ad-hoc signature has no team, so under the hardened runtime the app couldn't load Sparkle: neither there.
sign() {
  if [ "$SIGN" = - ]; then codesign --force --sign - "$@"; return; fi
  for try in 1 2 3; do  # Apple's timestamp server now and then doesn't answer
    codesign --force --sign "$SIGN" --options runtime --timestamp "$@" && return
    sleep 5
  done
  return 1
}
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
  plutil -replace CFBundleIdentifier -string "$ID.$3" "$dir/Info.plist"
  sign --entitlements Resources/QuickLook/QuickLook.entitlements "$APP/Contents/PlugIns/$1.appex"
}

bundle() {
  . "Resources/Editions/$1.conf"
  [ "$CONFIG" = release ] || SIGN=-
  # Anyone can build from source: without the maintainer's certificate the app is signed for this Mac.
  [ "$SIGN" = - ] || security find-identity -v | grep -q "\"$SIGN: " || { echo "No \"$SIGN\" certificate: signed for this Mac only"; SIGN=-; }
  swift build -c "$CONFIG" --product "$PRODUCT" $LINK
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
  cp "$BINDIR/$PRODUCT" "$APP/Contents/MacOS/Featherview"
  # Sparkle (spec "Updates"): its helpers are signed before the framework, each on its own (not --deep: it would
  # give the app's options to all of them and drop the Downloader's entitlements).
  if [ -n "$SPARKLE" ]; then
    ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
    for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
      sign --preserve-metadata=entitlements "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/$part"
    done
    sign "$APP/Contents/Frameworks/Sparkle.framework"
  fi
  cp Resources/Info.plist "$APP/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$ID" "$APP/Contents/Info.plist"
  if [ -z "$SPARKLE" ]; then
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
  # Never `.thumbnail` / `.preview`: unsigned releases used those IDs, and macOS asks before a signed extension may
  # open their sandbox folders ("differs from previously used versions"); thumbnails stay away until answered.
  appex FeatherviewThumbnail Resources/QuickLook/Thumbnail-Info.plist thumbnails
  appex FeatherviewPreview Resources/QuickLook/Preview-Info.plist previews
  # A release missing an architecture in any binary would not launch on that Mac.
  if [ "$CONFIG" = release ]; then
    find "$APP" -type f -perm -u+x | while read -r bin; do
      file -b "$bin" | grep -q Mach-O || continue
      archs="$(lipo -archs "$bin")"
      case " $archs " in *" arm64 "*) ;; *) echo "error: $bin lacks arm64 ($archs)" >&2; exit 1;; esac
      case " $archs " in *" x86_64 "*) ;; *) echo "error: $bin lacks x86_64 ($archs)" >&2; exit 1;; esac
    done
  fi
  entitlements="$ENTITLEMENTS"
  # TestFlight takes only an app with its provisioning profile and the two IDs from it in the signature. Without a
  # certificate macOS wouldn't launch an app that claims them.
  profile="Resources/Editions/$1.provisionprofile"
  if [ "$SIGN" != - ] && [ -f "$profile" ]; then
    cat "$profile" > "$APP/Contents/embedded.provisionprofile"  # not cp: it would bring the download's quarantine flag
    entitlements="build/$1.entitlements"
    cp "$ENTITLEMENTS" "$entitlements"
    security cms -D -i "$profile" -o build/profile.plist
    for key in com.apple.application-identifier com.apple.developer.team-identifier; do
      /usr/libexec/PlistBuddy -c "Add :$key string $(/usr/libexec/PlistBuddy -c "Print :Entitlements:$key" build/profile.plist)" "$entitlements"
    done
  fi
  sign --entitlements "$entitlements" "$APP"
  scripts/check-bundle.sh "$1"
  echo "$APP"
}

for edition in $EDITIONS; do bundle "$edition"; done
