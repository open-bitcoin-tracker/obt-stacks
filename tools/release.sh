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
set -euo pipefail
cd "$(dirname "$0")/.."

repo=open-bitcoin-tracker/obt-stacks
publisher=Max-Hodler
package=com.openbitcointracker.app
cert=4d8c8bd33765f37844b3a2244d7cb2ba2d5a97862cb016bfa923e68bf3e7875e

die() { echo "release: $*" >&2; exit 1; }
as_publisher() { GH_TOKEN="$(gh auth token --user "$publisher")" gh "$@"; }

patterns="$(git rev-parse --path-format=absolute --git-common-dir)/identity-patterns"
work=$(mktemp -d /tmp/obt-release.XXXXXX)
trap 'rm -rf "$work"' EXIT

grep -q '[^[:space:]]' "$patterns" 2>/dev/null || die "list the personal details to look for in $patterns"
{ grep '[^[:space:]]' "$patterns"; printf '%s\n' "${HOME##*/}"; } > "$work/patterns"
export LC_ALL=C.UTF-8 # For accented letters.

# Fails if a file or folder mentions a personal detail. Names no match, so the
# output is safe to share.
scan() {
  local status=0
  grep -rlaiE -f "$work/patterns" "$1" > "$work/hits" || status=$?
  [ "$status" -le 1 ] || die "could not scan $2"
  [ ! -s "$work/hits" ] || { sed "s#^$work/##" "$work/hits" >&2; die "personal details found in $2"; }
}

check_apk() {
  rm -rf "$work/apk"
  mkdir "$work/apk"
  unzip -qo "$1" -d "$work/apk"
  scan "$work/apk" "the APK"
  # Any home folder is a leak, whoever it belongs to.
  if grep -rqaE '(file://)?/(home|Users)/[^/[:space:]]+/[^[:space:]]*\.dart_tool' "$work/apk"; then
    die "the APK was built inside a home folder"
  fi
  # Drop NULs so UTF-16 text is searched too.
  find "$work/apk" -type f -exec cat {} + | tr -d '\000' > "$work/flat"
  scan "$work/flat" "the APK's UTF-16 text"
  rm "$work/flat"
  "$tools/apksigner" verify --print-certs "$1" > "$work/certs"
  grep -q "certificate SHA-256 digest: $cert" "$work/certs" || die "the APK isn't signed with the release key"
  "$tools/aapt2" dump badging "$1" > "$work/badging"
  grep -q "^package: name='$package' versionCode='$code' versionName='$version'" "$work/badging" ||
    die "the APK isn't $package $version ($code)"
}

full=$(sed -n 's/^version: *//p' pubspec.yaml)
version=${full%+*}
code=${full#*+}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $code =~ ^[0-9]+$ ]] || die "unexpected version in pubspec.yaml: $full"
tag="v$version"
name="OBT-Stacks-$tag.apk"
out="$PWD/build/release"
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/.local/share/android/Sdk}}
tools=$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -1)
[ -x "$tools/apksigner" ] || die "Android build-tools not found; set ANDROID_HOME"
[ -z "$(git status --porcelain)" ] || die "commit or remove your changes first"
[ -s "fastlane/metadata/android/en-US/changelogs/$code.txt" ] || die "changelog $code.txt is missing"

case "${1:-}" in
build)
  [ -s "${BTC_KEYSTORE_PROPERTIES:-}" ] || die "BTC_KEYSTORE_PROPERTIES must point to the signing file"
  git clone -q --no-hardlinks . "$work/src"
  git -C "$work/src" checkout -q --detach "$(git rev-parse HEAD)"
  (cd "$work/src" && flutter build apk --release --target-platform android-arm,android-arm64)
  apk="$work/src/build/app/outputs/flutter-apk/app-release.apk"
  check_apk "$apk"
  rm -rf "$out"
  mkdir -p "$out"
  cp "$apk" "$out/$name"
  (cd "$out" && sha256sum "$name" > SHA256SUMS)
  git rev-parse HEAD > "$out/COMMIT"
  echo "Ready: $out/$name"
  ;;
publish)
  notes=${2:-}
  [ -s "$notes" ] || die "pass the release notes file"
  [ "$(cat "$out/COMMIT" 2>/dev/null)" = "$(git rev-parse HEAD)" ] || die "run 'build' on this commit first"
  (cd "$out" && sha256sum --quiet -c SHA256SUMS) || die "the APK changed since it was built"
  check_apk "$out/$name"
  git fetch -q origin main
  git merge-base --is-ancestor origin/main HEAD || die "origin/main has commits this one lacks"
  [ -z "$(git ls-remote origin "refs/tags/$tag")" ] || die "$tag is already published"
  # Everything about to become public, besides the APK.
  cp "$notes" "$work/notes"
  scan "$work/notes" "the release notes"
  git log -p --format=fuller origin/main..HEAD > "$work/commits"
  scan "$work/commits" "the outgoing commits"
  if ! git rev-parse -q --verify "refs/tags/$tag" > /dev/null; then
    git tag -a "$tag" -m "OBT Stacks $version"
  fi
  [ "$(git rev-parse "$tag^{commit}")" = "$(git rev-parse HEAD)" ] || die "$tag points to another commit"
  git cat-file -p "$tag" > "$work/tag"
  scan "$work/tag" "the tag"
  git push --atomic origin HEAD:refs/heads/main "refs/tags/$tag"
  as_publisher release create "$tag" "$out/$name" "$out/SHA256SUMS" -R "$repo" \
    --verify-tag --title "$tag" --notes-file "$notes"
  ;;
*)
  die "usage: bash tools/release.sh build | publish <notes.md>"
  ;;
esac
