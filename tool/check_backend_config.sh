#!/bin/sh
# Fails a release build that has no backend URL / API key compiled in.
# Without them the app builds fine but silently has no upload option.
#
# Xcode runs this from a build phase (ios/Runner.xcodeproj). It reads
# DART_DEFINES, which Flutter writes to ios/Flutter/Generated.xcconfig as
# comma-separated base64 "NAME=value" pairs. Android does the same check
# in android/app/build.gradle.kts.
#
# Usage: check_backend_config.sh <configuration>   (only "Release" is checked)

[ "$1" = "Release" ] || exit 0

url=""
key=""
old_ifs=$IFS
IFS=,
for encoded in ${DART_DEFINES:-}; do
  pair=$(printf '%s' "$encoded" | base64 --decode 2>/dev/null) || continue
  case "$pair" in
    HAR_BACKEND_URL=*) url=${pair#HAR_BACKEND_URL=} ;;
    HAR_API_KEY=*) key=${pair#HAR_API_KEY=} ;;
  esac
done
IFS=$old_ifs

problem=""
if [ -z "$url" ] || [ -z "$key" ]; then
  problem="HAR_BACKEND_URL and/or HAR_API_KEY are not set"
elif [ "$url" = "https://har.example.org" ]; then
  problem="config/backend.json still has the example values"
fi

if [ -n "$problem" ]; then
  echo "error: Release build without backend config: $problem." >&2
  echo "error: Build with --dart-define-from-file=config/backend.json (see config/backend.example.json)." >&2
  exit 1
fi
