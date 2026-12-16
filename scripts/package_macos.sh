#!/usr/bin/env bash
set -euo pipefail

: "${RELEASE_TAG:?}" "${MACOS_ARCH:?}" "${GITHUB_OUTPUT:?}" "${RUNNER_TEMP:?}"
case "$MACOS_ARCH" in
  universal) required_archs=(arm64 x86_64) ;;
  x86_64|arm64) required_archs=("$MACOS_ARCH") ;;
  *) echo "Unsupported macOS architecture: $MACOS_ARCH" >&2; exit 1 ;;
esac

app="build/macos/Build/Products/Release-real/QAQ.app"
if [[ -n "${NOTARIZED_APP:-}" ]]; then
  app="$NOTARIZED_APP"
  codesign --verify --deep --strict "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute "$app"
fi
executable="$app/Contents/MacOS/QAQ"
if [[ ! -f "$executable" ]] || ! lipo "$executable" -verify_arch "${required_archs[@]}"; then
  echo "Expected a $MACOS_ARCH release executable at $executable." >&2
  exit 1
fi
widget="$app/Contents/PlugIns/CourseWidget.appex"
if [[ ! -x "$widget/Contents/MacOS/CourseWidget" ]]; then
  echo "Missing embedded course widget at $widget." >&2
  exit 1
fi
while IFS= read -r -d '' binary; do
  if [[ "$(file -b "$binary")" == Mach-O* ]]; then
    lipo "$binary" -verify_arch "${required_archs[@]}"
  fi
done < <(find "$app" -type f -print0)

secrets=(
  MACOS_CERTIFICATE_BASE64
  MACOS_CERTIFICATE_PASSWORD
  MACOS_NOTARY_API_KEY_BASE64
  MACOS_NOTARY_KEY_ID
  MACOS_NOTARY_ISSUER_ID
)
missing=()
for name in "${secrets[@]}"; do
  if [[ -z "${!name:-}" ]]; then missing+=("$name"); fi
done

create_dmg() {
  local output="$work/image"
  mkdir "$output"
  # Use create-dmg's Finder layout. The release path signs the finished image below.
  "$RUNNER_TEMP/dmg-tools/node_modules/.bin/create-dmg" "$app" "$output" \
    --dmg-title=QAQ --no-version-in-filename --no-code-sign
  local images=("$output"/*.dmg)
  [[ ${#images[@]} -eq 1 && -f "${images[0]}" ]] || {
    echo "Expected exactly one DMG in $output" >&2
    return 1
  }
  mv "${images[0]}" "$1"
  hdiutil verify "$1"
}

mkdir -p dist
work="$(mktemp -d "$RUNNER_TEMP/qaq-macos.XXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ ${#missing[@]} -eq ${#secrets[@]} && -z "${NOTARIZED_APP:-}" ]]; then
  echo "::warning::macOS signing secrets are unset. The ad hoc signed build will only be available as a workflow artifact."
  codesign --verify --deep --strict "$app"
  create_dmg "dist/QAQ-$RELEASE_TAG-macos-$MACOS_ARCH-adhoc.dmg"
  echo "artifact-name=macos-adhoc-$MACOS_ARCH" >> "$GITHUB_OUTPUT"
  exit 0
elif [[ ${#missing[@]} -gt 0 ]]; then
  printf 'Missing required GitHub Actions secret: %s\n' "${missing[@]}" >&2
  exit 1
fi

keychain="$work/signing.keychain-db"
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
umask 077

printf '%s' "$MACOS_CERTIFICATE_BASE64" | base64 -D > "$work/certificate.p12"
printf '%s' "$MACOS_NOTARY_API_KEY_BASE64" | base64 -D > "$work/notary.p8"
password="$(openssl rand -hex 24)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security import "$work/certificate.p12" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain"

security list-keychains -d user
security find-identity -v -p codesigning
security find-identity -v -p codesigning "$keychain"

identity="$(security find-identity -v -p codesigning "$keychain" |
  awk '/"Developer ID Application:/ { print $2; exit }')"
if [[ -z "$identity" ]]; then
  echo 'The certificate must contain a valid Developer ID Application identity.' >&2
  exit 1
fi

sign() {
  codesign --force --sign "$identity" --keychain "$keychain" --timestamp --options runtime "$@"
}

if [[ -z "${NOTARIZED_APP:-}" ]]; then
  # Developer ID builds use the signing team's macOS App Group for both targets.
  team="$(security find-identity -v -p codesigning "$keychain" |
    awk -v identity="$identity" '$2 == identity {print $NF}' | tr -d '()"')"
  if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    echo 'Cannot determine the Developer ID team for the course widget.' >&2
    exit 1
  fi
  for target in Runner/Release CourseWidget/CourseWidget; do
    output="$work/${target##*/}.entitlements"
    cp "macos/$target.entitlements" "$output"
    /usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $team.dev.umeow.qaq.mac" "$output"
  done

  # Sign native code and nested bundles before sealing the outer application.
  while IFS= read -r -d '' item; do
    if [[ "$item" == "$widget" ]]; then
      sign --entitlements "$work/CourseWidget.entitlements" "$item"
    elif [[ -d "$item" ]] || [[ "$(file -b "$item")" == Mach-O* ]]; then
      sign --preserve-metadata=entitlements "$item"
    fi
  done < <(find "$app/Contents" -depth \( \
    -type f -o -type d \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' -o -name '*.appex' \) \
    \) -print0)
  sign --entitlements "$work/Release.entitlements" "$app"
  codesign --verify --deep --strict "$app"
fi

dmg="dist/QAQ-$RELEASE_TAG-macos-$MACOS_ARCH.dmg"
umask 022
create_dmg "$dmg"
codesign --force --sign "$identity" --keychain "$keychain" --timestamp "$dmg"
codesign --verify --strict "$dmg"
xcrun notarytool submit "$dmg" --wait \
  --key "$work/notary.p8" --key-id "$MACOS_NOTARY_KEY_ID" --issuer "$MACOS_NOTARY_ISSUER_ID"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

echo "artifact-name=release-macos-$MACOS_ARCH" >> "$GITHUB_OUTPUT"
