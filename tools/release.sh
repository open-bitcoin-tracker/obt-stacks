#!/usr/bin/env bash
# Builds, checks and publishes a release. The only supported way to publish:
# Flutter writes the build folder's path into the APK, so one built inside a home
# folder exposes the maintainer's name.
#
#   bash tools/release.sh build              Build and check build/release/<apk>
#   bash tools/release.sh publish <notes.md> Push main and the tag, then publish
#
# Commit the version bump and changelog first. Personal details to look for come
# from .git/identity-patterns, one extended regex per line. Never commit them.
# Both commands can be run again after a failure.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C.UTF-8 # For accented letters.

repo=open-bitcoin-tracker/obt-stacks
cert=4d8c8bd33765f37844b3a2244d7cb2ba2d5a97862cb016bfa923e68bf3e7875e

die() { echo "release: $*" >&2; exit 1; }

work=$(mktemp -d /tmp/obt-release.XXXXXX)
trap 'rm -rf "$work"' EXIT

patterns="$(git rev-parse --path-format=absolute --git-common-dir)/identity-patterns"
grep '[^[:space:]]' "$patterns" > "$work/patterns" || die "list the personal details to look for in $patterns"

# Fails if a file or folder mentions a personal detail.
scan() {
  local status=0
  grep -rlaiE -f "$work/patterns" "$1" || status=$?
  [ "$status" -eq 1 ] || die "personal details found in $2, or it could not be read"
}

full=$(sed -n 's/^version: *//p' pubspec.yaml)
version=${full%+*}
code=${full#*+}
tag="v$version"
apk="build/release/OBT-Stacks-$tag.apk"

check_apk() {
  local tools
  tools=$(find "${ANDROID_HOME:-$HOME/.local/share/android/Sdk}/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -1)
  unzip -q "$1" -d "$work/apk"
  scan "$work/apk" "the APK"
  "$tools/apksigner" verify --print-certs "$1" > "$work/info"
  "$tools/aapt2" dump badging "$1" >> "$work/info"
  grep -q "certificate SHA-256 digest: $cert" "$work/info" || die "the APK isn't signed with the release key"
  grep -q "versionCode='$code' versionName='$version'" "$work/info" || die "the APK isn't version $full"
}

[ -z "$(git status --porcelain)" ] || die "commit or remove your changes first"
[ -s "fastlane/metadata/android/en-US/changelogs/$code.txt" ] || die "changelog $code.txt is missing"

case "${1:-}" in
build)
  git clone -q --no-hardlinks . "$work/src"
  (cd "$work/src" && flutter build apk --release --target-platform android-arm,android-arm64)
  check_apk "$work/src/build/app/outputs/flutter-apk/app-release.apk"
  mkdir -p build/release
  cp "$work/src/build/app/outputs/flutter-apk/app-release.apk" "$apk"
  git rev-parse HEAD > "$apk.commit"
  echo "Ready: $apk"
  ;;
publish)
  notes=${2:-}
  [ -s "$notes" ] || die "pass the release notes file"
  [ "$(cat "$apk.commit" 2>/dev/null)" = "$(git rev-parse HEAD)" ] || die "run 'build' on this commit first"
  check_apk "$apk"
  git fetch -q origin main
  git rev-parse -q --verify "refs/tags/$tag" > /dev/null || git tag -a "$tag" -m "OBT Stacks $version"
  [ "$(git rev-parse "$tag^{commit}")" = "$(git rev-parse HEAD)" ] || die "$tag points to another commit"
  # Everything else about to become public.
  { cat "$notes"; git cat-file -p "$tag"; git log -p --format=fuller origin/main..HEAD; } > "$work/outgoing"
  scan "$work/outgoing" "the notes, tag or commits"
  # Git refuses to overwrite newer commits or a different tag of the same name.
  git push --atomic origin HEAD:refs/heads/main "refs/tags/$tag"
  (cd build/release && sha256sum "${apk##*/}") > "$work/SHA256SUMS"
  GH_TOKEN="$(gh auth token --user Max-Hodler)" gh release create "$tag" "$apk" "$work/SHA256SUMS" \
    -R "$repo" --verify-tag --title "$tag" --notes-file "$notes"
  ;;
*)
  die "usage: bash tools/release.sh build | publish <notes.md>"
  ;;
esac
