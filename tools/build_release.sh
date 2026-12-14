#!/usr/bin/env bash
# Release builds, smaller (docs/audit/mobile-size.md): the Dart symbols go to build/symbols/<target> instead of into
# the app (keep that folder for each release: `flutter symbolize` reads crash traces with it), and Android ships one
# APK per CPU, or an app bundle for Play.
#   tools/build_release.sh apk      # build/app/outputs/flutter-apk/app-<abi>-release.apk
#   tools/build_release.sh bundle   # build/app/outputs/bundle/release/app-release.aab
#   tools/build_release.sh ios      # flutter build ios --release (install with Xcode, see CLAUDE.md)
#   tools/build_release.sh ipa
set -euo pipefail
cd "$(dirname "$0")/.."
target="${1:-apk}"
symbols="build/symbols/$target"
case "$target" in
  apk)    flutter build apk --release --split-per-abi --split-debug-info="$symbols" ;;
  bundle) flutter build appbundle --release --split-debug-info="$symbols" ;;
  ios)    flutter build ios --release --split-debug-info="$symbols" ;;
  ipa)    flutter build ipa --split-debug-info="$symbols" ;;
  *) echo "usage: $0 apk|bundle|ios|ipa" >&2; exit 2 ;;
esac
echo "symbols for crash traces: $symbols (keep them with this release)"
