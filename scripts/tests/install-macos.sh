#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
set -eu
installer="$(dirname "$0")/../install.sh"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
# Exercise the actual replacement block without a DMG or access to /Applications.
sed -n '/^    TARGET="\/Applications\//,/^    hdiutil detach /p' "$installer" |
  sed 's|/Applications/|./Applications/|g' > "$root/replace.sh"
cd "$root"
BASENAME="Quip Node Manager.app"
APP_NAME="./source/$BASENAME"
MOUNT_DIR=unused
app="./Applications/$BASENAME"
mkdir -p "$APP_NAME" Applications
echo new > "$APP_NAME/version"
hdiutil() { :; }
info() { echo "$*"; }
cp() {
  if [ "$scenario" = copy ]; then
    mkdir "$3"
    return 1
  fi
  command cp "$@"
}
mv() {
  case "$scenario:$1" in
    rename:*/new|rollback:*/new|rollback:*/previous) return 1 ;;
  esac
  command mv "$@"
}
for scenario in fresh copy rename update rollback; do
  if [ "$scenario" != fresh ]; then
    echo old > "$app/version"
  fi
  set +e
  (set -e; . ./replace.sh)
  status=$?
  set -e
  case "$scenario" in
    fresh|update) [ "$status" = 0 ] && [ "$(cat "$app/version")" = new ] || exit 1 ;;
    copy|rename) [ "$status" != 0 ] && [ "$(cat "$app/version")" = old ] || exit 1 ;;
    rollback)
      [ "$status" != 0 ] || exit 1
      [ "$(cat ./Applications/.quip-install.*/previous/version)" = old ]
      ;;
  esac
  if [ "$scenario" != rollback ]; then
    [ -z "$(find Applications -name '.quip-install.*')" ]
  fi
  echo "PASS $scenario"
done
