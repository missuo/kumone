#!/bin/bash
# Builds Kumone with SwiftPM and wraps the product into a .app bundle.
# Usage: Scripts/build-app.sh [debug|release]
# Set SIGN_IDENTITY when building for Developer ID distribution. The archived
# framework keeps that identity; signing only the outer app cannot change it.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

CONF="${1:-debug}"
APP_NAME="Kumone"
BUNDLE_ID="sb.moe.kumone"
# Version resolution: environment > version.env > defaults.
ENV_MARKETING_VERSION="${MARKETING_VERSION:-}"
ENV_BUILD_NUMBER="${BUILD_NUMBER:-}"
MARKETING_VERSION="0.1.0"
BUILD_NUMBER="1"
[ -f "$ROOT/version.env" ] && source "$ROOT/version.env"
[ -n "$ENV_MARKETING_VERSION" ] && MARKETING_VERSION="$ENV_MARKETING_VERSION"
[ -n "$ENV_BUILD_NUMBER" ] && BUILD_NUMBER="$ENV_BUILD_NUMBER"

SPARKLE_FEED_URL="https://github.com/missuo/kumone/releases/latest/download/appcast.xml"
SPARKLE_PUBLIC_ED_KEY="RHEhllstUuuVrVDCPGrbhg/8LivSzpuZB9X3u3xdV5o="

BUILD_DIR="$ROOT/.build/app"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
GIT_COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
STEM_RESOURCES_VERSION="$GIT_COMMIT-$BUILD_NUMBER"

# ARCHES="arm64 x86_64" builds a universal binary (CI release); default is
# the host architecture for fast dev loops. Each architecture is built on its
# own and the slices are joined with lipo: a multi-`--arch` SwiftPM build
# switches to XCBuild, which compiles mlx-swift's .metal sources and so needs
# a Metal Toolchain that GitHub's runners do not reliably provide. The
# kernels come from the pinned, sha-checked fetch below instead.

# Extra SwiftPM flags from the environment, e.g. on a Command-Line-Tools-only
# macOS 27 machine: SWIFT_BUILD_FLAGS="--build-system native" together with
# SDKROOT=…/MacOSX26.5.sdk (the Swift Build backend wants a `metal` compiler
# CLT does not ship, and the 27 SDK's SwiftUI macros need a plugin it lacks).
EXTRA_FLAGS=()
for flag in ${SWIFT_BUILD_FLAGS:-}; do
  EXTRA_FLAGS+=("$flag")
done

# Record the real SDK version in the linked binary. Left to itself, SwiftPM
# passes the deployment target as both the minimum *and* the SDK version on
# the linker's `-platform_version` flag, so the app reads as one built with
# the macOS 15 SDK — and the system then gives it the legacy window
# appearance on macOS 26/27 (no current-generation chrome) even though it was
# built on a machine running the new SDK.
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || true)"
if [ -n "$SDK_VERSION" ]; then
  EXTRA_FLAGS+=(-Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$SDK_VERSION")
fi

# Siri / Shortcuts (App Intents). The system finds an app's intents through
# Contents/Resources/Metadata.appintents, which Xcode writes with
# `appintentsmetadataprocessor` and SwiftPM never does. The processor reads
# the compiler's constant-value dumps (*.swiftconstvalues) of the types that
# conform to these protocols, so ask for them explicitly — Swift Build (the
# default since Xcode 27) already emits them, the native build system only on
# request, and the flags are harmless to the former. The list is the one
# Xcode 27.2 passes; the path must not change between runs or every build
# starts from scratch.
APP_INTENTS_PROTOCOLS="$ROOT/.build/appintents-const-protocols.json"
mkdir -p "$ROOT/.build"
APP_INTENTS_PROTOCOL_LIST='["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","AppUnionValue","AppUnionValueCasesProviding","DynamicMigration_v1","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","StaticMigration_v1","TransientEntity","_AssistantIntentsProvider","_GenerativeFunctionExtractable","_IntentValueRepresentable"]'
if [ "$(cat "$APP_INTENTS_PROTOCOLS" 2>/dev/null)" != "$APP_INTENTS_PROTOCOL_LIST" ]; then
  printf '%s' "$APP_INTENTS_PROTOCOL_LIST" > "$APP_INTENTS_PROTOCOLS"
fi
# Older toolchains (Xcode 26) only take the protocol list as a frontend flag;
# probe the driver once and fall back to -Xfrontend there.
APP_INTENTS_PROBE_DIR="$(mktemp -d)"
printf 'let x = 1\n' > "$APP_INTENTS_PROBE_DIR/probe.swift"
if xcrun swiftc -typecheck -emit-const-values -const-gather-protocols-list "$APP_INTENTS_PROTOCOLS" \
     "$APP_INTENTS_PROBE_DIR/probe.swift" >/dev/null 2>&1; then
  EXTRA_FLAGS+=(-Xswiftc -emit-const-values -Xswiftc -const-gather-protocols-list -Xswiftc "$APP_INTENTS_PROTOCOLS")
elif xcrun swiftc -typecheck -emit-const-values -Xfrontend -const-gather-protocols-list \
     -Xfrontend "$APP_INTENTS_PROTOCOLS" "$APP_INTENTS_PROBE_DIR/probe.swift" >/dev/null 2>&1; then
  EXTRA_FLAGS+=(-Xswiftc -emit-const-values -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-list
                -Xswiftc -Xfrontend -Xswiftc "$APP_INTENTS_PROTOCOLS")
else
  echo "warning: this Swift compiler cannot emit const values for App Intents;" >&2
  echo "         Siri / Shortcuts metadata may be incomplete." >&2
fi
rm -rf "$APP_INTENTS_PROBE_DIR"

# ${arr[@]+...} keeps macOS's bash 3.2 happy under set -u with empty arrays
build_slice() { # [triple] — prints nothing; sets SLICE_BIN_PATH
  local triple_flags=()
  [ -n "${1:-}" ] && triple_flags=(--triple "$1")
  swift build -c "$CONF" ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} \
    ${triple_flags[@]+"${triple_flags[@]}"} --product "$APP_NAME"
  SLICE_BIN_PATH="$(swift build -c "$CONF" ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"} \
    ${triple_flags[@]+"${triple_flags[@]}"} --show-bin-path)"
}

SLICE_BINARIES=()
if [ -n "${ARCHES:-}" ]; then
  # Xcode 27's default build system (Swift Build) gives every triple the same
  # bin path, so the next slice overwrites this one: keep a copy of each
  # slice's binary as it is built, and check it holds that architecture.
  SLICE_DIR="$ROOT/.build/slices"
  rm -rf "$SLICE_DIR"
  mkdir -p "$SLICE_DIR"
  for arch in $ARCHES; do
    build_slice "$arch-apple-macosx"
    cp "$SLICE_BIN_PATH/$APP_NAME" "$SLICE_DIR/$APP_NAME-$arch"
    if [ "$(lipo -archs "$SLICE_DIR/$APP_NAME-$arch")" != "$arch" ]; then
      echo "error: the $arch slice holds $(lipo -archs "$SLICE_DIR/$APP_NAME-$arch")" >&2
      exit 1
    fi
    SLICE_BINARIES+=("$SLICE_DIR/$APP_NAME-$arch")
    # Resources and the metallib search below use the first slice's tree;
    # every slice carries the same resources.
    BIN_PATH="${BIN_PATH:-$SLICE_BIN_PATH}"
  done
else
  build_slice ""
  BIN_PATH="$SLICE_BIN_PATH"
  SLICE_BINARIES+=("$BIN_PATH/$APP_NAME")
fi

rm -rf "$BUILD_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

if [ "${#SLICE_BINARIES[@]}" -gt 1 ]; then
  lipo -create "${SLICE_BINARIES[@]}" -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
else
  cp "${SLICE_BINARIES[0]}" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Keep crash symbols outside the app before removing release-only local symbols.
# The dSYM UUID still matches the stripped binary; debug builds stay debuggable.
if [ "$CONF" = "release" ]; then
  xcrun dsymutil "$APP_BUNDLE/Contents/MacOS/$APP_NAME" \
    -o "$BUILD_DIR/$APP_NAME.app.dSYM"
  xcrun strip -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi

# Embed Sparkle.framework (SwiftPM binary artifact) into Contents/Frameworks.
SPARKLE_FW="$(find "$ROOT/.build/artifacts" -type d -name 'Sparkle.framework' -path '*macos*' 2>/dev/null | head -n1)"
if [ -z "$SPARKLE_FW" ]; then
  echo "ERROR: Sparkle.framework not found under .build/artifacts" >&2
  exit 1
fi
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
cp -a "$SPARKLE_FW" "$APP_BUNDLE/Contents/Frameworks/"

# MLX's Metal kernels, for AutoMix stem transitions. Package them compressed
# in a signed resource framework, loaded from Application Support on first use.
# Sources, most specific first:
#   1. $BIN_PATH/mlx.metallib — placed beside this very configuration's binary
#      by Scripts/fetch-mlx-metallib.sh (Command Line Tools builds).
#   2. The kernels SwiftPM compiled in this build — with Xcode (and its Metal
#      Toolchain) mlx-swift's sources become
#      $BIN_PATH/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib and
#      no file named mlx.metallib exists. Built from the pinned sources by
#      this same invocation, so it cannot be stale.
#   3. Any other mlx.metallib under .build (e.g. fetched into another
#      configuration's directory) — fetch-mlx-metallib.sh sha-checks what it
#      installs, so this is still the pinned MLX version.
# Without any of them the app would never pre-render stem hand-overs
# (StemKit.ResidentStemSeparator.isRunnable says no).
CMLX_METALLIB="$BIN_PATH/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
if [ -f "$BIN_PATH/mlx.metallib" ]; then
  METALLIB="$BIN_PATH/mlx.metallib"
elif [ -f "$CMLX_METALLIB" ]; then
  METALLIB="$CMLX_METALLIB"
else
  METALLIB="$(find "$ROOT/.build" -name 'mlx.metallib' -not -path "$BUILD_DIR/*" -print -quit 2>/dev/null || true)"
fi
if [ -z "$METALLIB" ] && [ "${FETCH_MLX_METALLIB:-0}" = "1" ]; then
  # CI: fetch the pinned, sha-verified kernels rather than compile them.
  "$SCRIPT_DIR/fetch-mlx-metallib.sh" "$BIN_PATH"
  METALLIB="$BIN_PATH/mlx.metallib"
fi
if [ -n "$METALLIB" ]; then
  echo "mlx.metallib <- $METALLIB"
  STEM_FRAMEWORK="$BUILD_DIR/KumoneStemResources.framework"
  mkdir -p "$STEM_FRAMEWORK/Versions/A/Resources"
  STEM_ARCH_FLAGS=()
  for arch in $(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME"); do
    STEM_ARCH_FLAGS+=(-arch "$arch")
  done
  xcrun clang -dynamiclib "${STEM_ARCH_FLAGS[@]}" -mmacosx-version-min=15.0 \
    -install_name '@rpath/KumoneStemResources.framework/Versions/A/KumoneStemResources' \
    "$SCRIPT_DIR/StemResources/Anchor.c" \
    -o "$STEM_FRAMEWORK/Versions/A/KumoneStemResources"
  cp "$SCRIPT_DIR/StemResources/Info.plist" "$STEM_FRAMEWORK/Versions/A/Resources/Info.plist"
  plutil -replace KumoneResourceVersion -string "$STEM_RESOURCES_VERSION" \
    "$STEM_FRAMEWORK/Versions/A/Resources/Info.plist"
  cp "$METALLIB" "$STEM_FRAMEWORK/Versions/A/Resources/default.metallib"
  ln -s A "$STEM_FRAMEWORK/Versions/Current"
  ln -s Versions/Current/Resources "$STEM_FRAMEWORK/Resources"
  ln -s Versions/Current/KumoneStemResources "$STEM_FRAMEWORK/KumoneStemResources"
  if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STEM_FRAMEWORK"
  else
    codesign --force --sign - "$STEM_FRAMEWORK"
  fi
  codesign --verify --strict "$STEM_FRAMEWORK"
  ditto -c -k --keepParent "$STEM_FRAMEWORK" \
    "$APP_BUNDLE/Contents/Resources/KumoneStemResources.zip"
else
  # Shipping without the kernels silently disables every stem hand-over and
  # is indistinguishable from a planner bug in the field (2026-08-31: a day
  # of "everything falls to stagedEQ" traced back to exactly this). Fail
  # loudly instead; a clean of .build eats the metallib, and the fix is one
  # command.
  echo "error: no mlx.metallib under .build and no compiled Cmlx kernels at" >&2
  echo "       $CMLX_METALLIB —" >&2
  echo "       the app would ship with stem separation disabled. Run" >&2
  echo "       Scripts/fetch-mlx-metallib.sh (after 'swift build -c release" >&2
  echo "       --product Kumone') first, or with Xcode install the Metal" >&2
  echo "       Toolchain (xcodebuild -downloadComponent MetalToolchain)." >&2
  exit 1
fi

# Localization tables → Bundle.main
cp "$ROOT/Sources/Kumone/Resources/PrivacyInfo.xcprivacy" "$APP_BUNDLE/Contents/Resources/"
for lproj in "$ROOT"/Sources/Kumone/Resources/*.lproj; do
  [ -d "$lproj" ] && cp -R "$lproj" "$APP_BUNDLE/Contents/Resources/"
done

# SwiftPM resource bundles (if any). mlx-swift_Cmlx.bundle only carries the
# kernels already archived in KumoneStemResources.zip, so it is left out.
find "$BIN_PATH" -maxdepth 1 -name '*.bundle' -not -name '*Tests*' \
  -not -name 'mlx-swift_Cmlx.bundle' -print0 |
  while IFS= read -r -d '' bundle; do
    cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
  done

# App icon: compile the Icon Composer bundle into Assets.car and keep the
# source bundle alongside for Liquid Glass light/dark rendering on macOS 26.
# MacAssets.xcassets carries the app's accent color (NSAccentColorName), so
# AppKit's own controls — switches, checkboxes, focus rings — draw in the
# app's red rather than the system blue (#255).
ICON_SOURCE="$ROOT/AppIcon.icon"
if [ -d "$ICON_SOURCE" ]; then
  cp -R "$ICON_SOURCE" "$APP_BUNDLE/Contents/Resources/AppIcon.icon"
  xcrun actool "$ICON_SOURCE" "$ROOT/MacAssets.xcassets" \
    --compile "$APP_BUNDLE/Contents/Resources" \
    --notices --warnings --errors \
    --output-partial-info-plist "$BUILD_DIR/icon-partial.plist" \
    --app-icon AppIcon \
    --accent-color AccentColor \
    --enable-on-demand-resources NO \
    --development-region zh-Hans \
    --target-device mac \
    --minimum-deployment-target 15.0 \
    --platform macosx >/dev/null
  if [ ! -f "$APP_BUNDLE/Contents/Resources/Assets.car" ]; then
    echo "ERROR: actool did not produce Assets.car" >&2
    exit 1
  fi
fi

printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>NSAccentColorName</key><string>AccentColor</string>
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key><string>AppIcon</string>
        </dict>
    </dict>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$MARKETING_VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>$BUNDLE_ID.link</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>kumone</string>
            </array>
        </dict>
    </array>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 MOE AI LLC</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key><true/>
    </dict>
    <key>KumoneGitCommit</key><string>$GIT_COMMIT</string>
    <key>KumoneResourceVersion</key><string>$STEM_RESOURCES_VERSION</string>
    <key>SUFeedURL</key><string>$SPARKLE_FEED_URL</string>
    <key>SUPublicEDKey</key><string>$SPARKLE_PUBLIC_ED_KEY</string>
    <key>SUEnableAutomaticChecks</key><true/>
</dict>
</plist>
PLIST

# App Intents metadata, the way Xcode builds it for an app that links a
# static library with intents in it: one pass over KumoneCore (the intents,
# the playlist entity) and one over the executable's own module (the
# AppShortcutsProvider, which must live in the app's module), merging the
# first. Then the same phrase validation and Siri phrase training Xcode runs.
# Without this the app still works; Siri and Shortcuts just don't know it.
generate_app_intents_metadata() {
  local processor
  if ! processor="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)"; then
    echo "warning: appintentsmetadataprocessor not found (Command Line Tools only?);" >&2
    echo "         building without Siri / Shortcuts support." >&2
    return 0
  fi
  local arch="${ARCHES%% *}"
  [ -n "$arch" ] || arch="$(uname -m)"
  local binary="${SLICE_BINARIES[0]}"
  local work="$BUILD_DIR/appintents"
  rm -rf "$work"
  mkdir -p "$work"

  # Where each module's *.swiftconstvalues land: Swift Build keeps them in
  # per-target, per-architecture intermediates; the native build system next
  # to the module's objects.
  local configuration intermediates
  configuration="$(basename "$BIN_PATH")"
  intermediates="$(dirname "$(dirname "$BIN_PATH")")/Intermediates.noindex"
  # Only the dumps of files that still exist are read: a stale one left by a
  # moved or deleted source would describe a type the binary no longer has.
  const_values_for() { # module, Swift Build target dir name -> list file
    local list="$work/$1.constvalues" dir source name
    : > "$list"
    for dir in "$intermediates/Kumone.build/$configuration/$2/Objects-normal/$arch" "$BIN_PATH/$1.build"; do
      while IFS= read -r source; do
        name="$(basename "$source" .swift)"
        for dump in "$dir/$name.swiftconstvalues" "$dir/$name.swift.swiftconstvalues"; do
          [ -f "$dump" ] && echo "$dump" >> "$list"
        done
      done < "$work/$1.sources"
      # Whole-module builds (release) write one dump for the whole module,
      # <target>-primary.swiftconstvalues, instead of one per source file.
      if [ ! -s "$list" ]; then
        for dump in "$dir"/*-primary.swiftconstvalues; do
          [ -f "$dump" ] && echo "$dump" >> "$list"
        done
      fi
      if [ -s "$list" ]; then
        echo "$list"
        return 0
      fi
    done
    echo "note: no .swiftconstvalues for $1 under $intermediates or $BIN_PATH;" >&2
    echo "       cannot write the App Intents metadata." >&2
    return 1
  }
  find "$ROOT/Sources/Kumone" -name '*.swift' -not -path '*/Resources/*' > "$work/KumoneCore.sources"
  find "$ROOT/Sources/KumoneLauncher" -name '*.swift' > "$work/KumoneLauncher.sources"
  local core_consts app_consts
  # A toolchain that can't emit const values (Xcode 26's driver in CI) still
  # builds a working app; it just ships without Siri / Shortcuts metadata.
  # Set KUMONE_REQUIRE_APP_INTENTS=1 to make that an error (releases).
  if ! core_consts="$(const_values_for KumoneCore KumoneCore-t.build)" \
     || ! app_consts="$(const_values_for KumoneLauncher "$APP_NAME-p.build")"; then
    if [ "${KUMONE_REQUIRE_APP_INTENTS:-0}" = "1" ]; then exit 1; fi
    echo "warning: building without Siri / Shortcuts metadata." >&2
    return 0
  fi

  local common=(
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$processor")")")"
    --sdk-root "$(xcrun --sdk macosx --show-sdk-path)"
    --xcode-version "$(xcodebuild -version 2>/dev/null | awk '/Build version/ { print $3 }')"
    --platform-family macOS --deployment-target 15.0
    --target-triple "$arch-apple-macos15.0"
    --binary-file "$binary"
    --force --compile-time-extraction --deployment-aware-processing
  )
  "$processor" "${common[@]}" --module-name KumoneCore --bundle-identifier "$BUNDLE_ID" \
    --output "$work/KumoneCore.appintents" \
    --source-file-list "$work/KumoneCore.sources" --swift-const-vals-list "$core_consts" \
    --no-app-shortcuts-localization >"$work/KumoneCore.log" 2>&1 \
    || { cat "$work/KumoneCore.log" >&2; exit 1; }
  local core_metadata="$work/KumoneCore.appintents/Metadata.appintents/extract.actionsdata"
  if [ ! -f "$core_metadata" ]; then
    cat "$work/KumoneCore.log" >&2
    echo "error: no App Intents found in KumoneCore" >&2
    exit 1
  fi
  echo "$core_metadata" > "$work/static-metadata.list"
  : > "$work/metadata.list"
  "$processor" "${common[@]}" --module-name KumoneLauncher --bundle-identifier "$BUNDLE_ID" \
    --output "$APP_BUNDLE/Contents/Resources" \
    --source-file-list "$work/KumoneLauncher.sources" --swift-const-vals-list "$app_consts" \
    --metadata-file-list "$work/metadata.list" \
    --static-metadata-file-list "$work/static-metadata.list" >"$work/app.log" 2>&1 \
    || { cat "$work/app.log" >&2; exit 1; }
  local metadata="$APP_BUNDLE/Contents/Resources/Metadata.appintents"
  if [ ! -f "$metadata/extract.actionsdata" ] \
    || ! grep -q '"autoShortcutProviderMangledName"' "$metadata/extract.actionsdata"; then
    cat "$work/app.log" >&2
    echo "error: $metadata is missing or has no App Shortcuts" >&2
    exit 1
  fi

  local strings training_sources=(--source-file "$APP_BUNDLE/Contents/Info.plist")
  for strings in "$ROOT"/Sources/Kumone/Resources/*.lproj/AppShortcuts.strings; do
    [ -f "$strings" ] || continue
    xcrun appshortcutstringsprocessor --source-file "$strings" --input-data-path "$metadata" \
      --platform-family macOS --deployment-target 15.0 --metadata-file-list "$work/metadata.list" \
      >"$work/strings.log" 2>&1 \
      || { cat "$work/strings.log" >&2; exit 1; }
    # It exits 0 on a key no phrase uses (a phrase edited in Swift but not
    # here), which would silently drop that language's phrase.
    if grep -Eq '"status" : "(warning|error)"' "$work/strings.log"; then
      cat "$work/strings.log" >&2
      echo "error: $strings does not match the App Shortcuts phrases" >&2
      exit 1
    fi
    training_sources+=(--source-file "$strings")
  done
  # Flexible phrase matching (macOS 14+). Writes <lang>.lproj/nlu.appintents.
  xcrun appintentsnltrainingprocessor --infoplist-path "$APP_BUNDLE/Contents/Info.plist" \
    --temp-dir-path "$work/ssu" --bundle-id "$BUNDLE_ID" \
    --product-path "$APP_BUNDLE/Contents/Resources" --extracted-metadata-path "$metadata" \
    --metadata-file-list "$work/metadata.list" "${training_sources[@]}" --archive-ssu-assets \
    >"$work/ssu.log" 2>&1 || { cat "$work/ssu.log" >&2; exit 1; }
  rm -rf "$work"
  echo "App Intents metadata: $metadata"
}
generate_app_intents_metadata

if [ -n "${ARCHES:-}" ]; then
  echo "Binary architectures: $(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME")"
fi

xattr -cr "$APP_BUNDLE" 2>/dev/null || true
codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built $APP_BUNDLE ($CONF, $GIT_COMMIT)"
