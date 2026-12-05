#!/bin/zsh
# Ships a new version of Lens to Emma: Lens picks it up on its own and offers "Install".
#
#   ./release.sh 1.0.1 "What changed, in plain words for Emma"
#
# Bumps the version, builds, signs and notarizes (package.sh), refuses to publish anything
# Apple hasn't notarized, saves the code to the private repo, and posts Lens.zip to the
# public releases repo that Lens checks for updates.
set -euo pipefail
cd "${0:A:h}"

VERSION="${1:?Usage: ./release.sh <version> \"what changed\"}"
NOTES="${2:-Improvements and fixes.}"
PLIST=Lens/Info.plist

# A version number already taken (say a release that died halfway) moves up to the next free one,
# so one failed release can never block the ones after it.
git fetch -q --tags origin
while git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; do
  echo "v$VERSION is taken, using the next number."
  VERSION="${VERSION%.*}.$(( ${VERSION##*.} + 1 ))"
done

BUILD_NUM=$(( $(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$PLIST") + 1 ))
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $VERSION" -c "Set CFBundleVersion $BUILD_NUM" "$PLIST"

./package.sh
spctl --assess --type execute build/release/stage/Lens.app || { echo "Not notarized: refusing to publish."; exit 1; }

# Save the new version number to main. Other changes may have merged while this built, so the
# number goes on top of the newest main (in a scratch copy, so nothing local is touched), and only
# once that's saved is the version tag claimed.
SAVE=$(mktemp -d)/lens-save
for try in 1 2 3 4 5; do
  git fetch -q origin main
  git worktree add -q --detach "$SAVE" origin/main
  /usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $VERSION" -c "Set CFBundleVersion $BUILD_NUM" "$SAVE/$PLIST"
  git -C "$SAVE" commit -q -am "Release $VERSION" -m "$NOTES"
  if git -C "$SAVE" push -q origin HEAD:main; then
    git -C "$SAVE" tag "v$VERSION"
    git -C "$SAVE" push -q origin "v$VERSION"
    git worktree remove --force "$SAVE"
    break
  fi
  git worktree remove --force "$SAVE"
  [ "$try" = 5 ] && { echo "Couldn't save the version number to main after 5 tries."; exit 1; }
  echo "main moved while building, trying again."
  sleep $(( try * 5 ))
done

gh release create "v$VERSION" "$HOME/Desktop/Lens.zip" --repo 1047ventures/lens-releases \
  --title "Lens $VERSION" --notes "$NOTES"
echo "Released Lens $VERSION. Emma's copy will offer it within a few hours (or at next launch)."
