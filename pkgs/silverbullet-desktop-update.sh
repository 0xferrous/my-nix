#!/usr/bin/env bash
# Bump pkgs/silverbullet-desktop.nix to the current SilverBullet Desktop stable
# release.
#
# SilverBullet Desktop has no GitHub repository (it is a closed-source Electron
# build) and no release index page, so nix-update cannot derive the version.
# The app embeds an electron-updater config pointing at
# release.silverbullet.md/electron/stable/linux/<arch>/, and electron-builder
# publishes the matching update feeds there:
#
#   x64:   latest-linux.yml
#   arm64: latest-linux-arm64.yml
#
# Each feed names the versioned artifact URL, its size, and its sha512, so
# refreshing the pin is two small HTTP GETs — no need to download the ~140 MB
# AppImages. The artifact URLs behind them are stable per version, unlike the
# "edge" channel.
#
# Refresh with `just update-silverbullet-desktop` (runs this script directly;
# `nix-update --use-update-script` would build the whole FHS dev-shell closure
# first).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

feed_base="https://release.silverbullet.md/electron/stable/linux"
file="pkgs/silverbullet-desktop.nix"

# Fetch a feed into the store to keep this script dependent on Nix only.
fetch() {
  local path
  path=$(
    nix store prefetch-file --json "$1" |
      sed -n 's/.*"storePath":"\([^"]*\)".*/\1/p'
  )
  if [ -z "$path" ]; then
    echo "could not fetch $1" >&2
    exit 1
  fi
  echo "$path"
}

field() {
  sed -nE "s/^ *(- )?$2: *//p" "$1" | head -n 1
}

x64_feed=$(fetch "$feed_base/x64/latest-linux.yml")
arm64_feed=$(fetch "$feed_base/arm64/latest-linux-arm64.yml")

version=$(field "$x64_feed" version)
arm64_version=$(field "$arm64_feed" version)
if [ -z "$version" ] || [ "$version" != "$arm64_version" ]; then
  echo "feed versions disagree: '$version' (x64) vs '$arm64_version' (arm64)" >&2
  exit 1
fi

x64_url=$(field "$x64_feed" url)
arm64_url=$(field "$arm64_feed" url)
for url in "$x64_url" "$arm64_url"; do
  if [[ $url != /electron/artifacts/$version/linux/* ]]; then
    echo "unexpected artifact path in the feeds: $url" >&2
    exit 1
  fi
done
if [[ $x64_url != */SilverBullet-$version-linux-x86_64.AppImage ]] ||
  [[ $arm64_url != */SilverBullet-$version-linux-arm64.AppImage ]]; then
  echo "unexpected artifact naming in the feeds: $x64_url / $arm64_url" >&2
  exit 1
fi

# electron-updater publishes sha512 digests in base64, which is already the SRI
# body Nix wants.
x64_hash="sha512-$(field "$x64_feed" sha512)"
arm64_hash="sha512-$(field "$arm64_feed" sha512)"

old_version=$(sed -nE 's/^  version = "([^"]+)";$/\1/p' "$file" | head -n 1)
mapfile -t old_hashes < <(grep -oE 'sha512-[A-Za-z0-9+/=]+' "$file")
if [ "${#old_hashes[@]}" -ne 2 ]; then
  echo "expected exactly two platform hashes in $file, found ${#old_hashes[@]}" >&2
  exit 1
fi

if [ "$old_version" = "$version" ] &&
  [ "${old_hashes[0]}" = "$x64_hash" ] &&
  [ "${old_hashes[1]}" = "$arm64_hash" ]; then
  echo "silverbullet-desktop is up to date at $version"
  exit 0
fi

# Bump the two platform `hash` entries by their enclosing platform block
# rather than by value: a hand-edited file may carry identical placeholders.
awk -v x86_64="$x64_hash" -v aarch64="$arm64_hash" '
  /"x86_64-linux" = \{/ { arch = "x86_64" }
  /"aarch64-linux" = \{/ { arch = "aarch64" }
  /hash = "sha512-/ {
    if (arch == "x86_64") sub(/sha512-[^"]*/, x86_64)
    else if (arch == "aarch64") sub(/sha512-[^"]*/, aarch64)
    arch = ""
  }
  { print }
' "$file" >"$file.tmp"
mv "$file.tmp" "$file"
sed -i "s|version = \"$old_version\";|version = \"$version\";|" "$file"

echo "silverbullet-desktop: $old_version -> $version"
