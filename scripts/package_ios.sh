#!/usr/bin/env bash
set -euo pipefail
: "${RUNNER_TEMP:?}" "${IOS_CERTIFICATE_PASSWORD:?}" "${IOS_CERTIFICATE_BASE64:?}"
: "${IOS_PROVISIONING_PROFILE_BASE64:?}" "${IOS_WIDGET_PROVISIONING_PROFILE_BASE64:?}"
work="$(mktemp -d "$RUNNER_TEMP/qaq-ios.XXXXXX")"
keychain="$work/signing.keychain-db"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
umask 077
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -f "$profiles/qaq-runner.mobileprovision" "$profiles/qaq-widget.mobileprovision"
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$profiles"
printf '%s' "$IOS_PROVISIONING_PROFILE_BASE64" | base64 -D > "$profiles/qaq-runner.mobileprovision"
printf '%s' "$IOS_WIDGET_PROVISIONING_PROFILE_BASE64" | base64 -D > "$profiles/qaq-widget.mobileprovision"
printf '%s' "$IOS_CERTIFICATE_BASE64" | base64 -D > "$work/distribution.p12"
password="$(openssl rand -hex 24)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/distribution.p12" -k "$keychain" -P "$IOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
unset IOS_CERTIFICATE_PASSWORD IOS_CERTIFICATE_BASE64 IOS_PROVISIONING_PROFILE_BASE64 IOS_WIDGET_PROVISIONING_PROFILE_BASE64
flutter build ipa --release --flavor real --no-pub --export-options-plist=ios/ExportOptions.plist
set -- build/ios/ipa/*.ipa
[[ $# == 1 && -s "$1" ]]
ditto -x -k "$1" "$work/unpacked"
app="$work/unpacked/Payload/Runner.app"
for bundle in "$app" "$app/PlugIns/CourseWidget.appex"; do
  codesign --verify --strict "$bundle"
  codesign -d --entitlements - --xml "$bundle" > "$work/entitlements.plist"
  plutil -lint "$work/entitlements.plist"
  [[ "$(plutil -extract get-task-allow raw "$work/entitlements.plist")" == false ]]
  /usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$work/entitlements.plist" | grep -Fx group.dev.umeow.qaq
done
