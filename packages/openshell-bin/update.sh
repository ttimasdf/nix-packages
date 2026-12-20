#!/usr/bin/env nix-shell
#!nix-shell -i bash -p curl jq binutils gnutar nix
# Regenerate releases.json for OpenShell releases: the CLI/gateway package from
# ai-openshell/packages and the prover from ai-openshell/openshell. Both follow
# the newest stable release by default; pass tags to pin either of them.
set -eu -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" &>/dev/null && pwd)"
JSON="$SCRIPT_DIR/releases.json"

OWNER="ai-openshell"
PACKAGE_REPO="packages"
PROVER_REPO="openshell"
PRE_CHANNEL_TAG="prereleases"

nix_cmd=(
  nix
  --extra-experimental-features
  "nix-command flakes"
)

if [[ $# -gt 2 ]]; then
  echo "usage: $0 [package-tag [prover-tag]]" >&2
  exit 1
fi

# Tag of the newest non-prerelease GitHub release of a repository, or empty.
latest_stable_tag() {
  curl --fail --silent --show-error \
    "https://api.github.com/repos/$OWNER/$1/releases?per_page=30" |
    jq --raw-output '[.[] | select(.prerelease | not)][0].tag_name // ""'
}

release_assets() {
  local repo="$1"
  local tag="$2"
  curl --fail --silent --show-error \
    "https://api.github.com/repos/$OWNER/$repo/releases/tags/$tag" |
    jq --raw-output '.assets[].name'
}

# Print "hash storePath" for a release asset, prefetching it into the store.
prefetch() {
  local repo="$1"
  local tag="$2"
  local name="$3"
  local json
  json="$("${nix_cmd[@]}" store prefetch-file --json "https://github.com/$OWNER/$repo/releases/download/$tag/$name")"
  jq --raw-output '"\(.hash) \(.storePath)"' <<<"$json"
}

# Debian versions may carry "~" (e.g. 0.1.14~pre.2-1); Nix compares "pre" as
# a prerelease tag and forbids "~".
nix_version_of_debian() {
  local debian_version="$1"
  debian_version="${debian_version%%-*}"
  echo "${debian_version//\~/-}"
}

# ---------------------------------------------------------------------------
# CLI and gateway: one .deb per architecture, version from debian/control.
# ---------------------------------------------------------------------------
if [[ $# -ge 1 ]]; then
  package_tag="$1"
else
  # Prefer the newest stable release; fall back to the rolling prerelease channel.
  package_tag="$(latest_stable_tag "$PACKAGE_REPO")"
  if [[ -z "$package_tag" ]]; then
    echo "no stable release found, using the '$PRE_CHANNEL_TAG' channel" >&2
    package_tag="$PRE_CHANNEL_TAG"
  fi
fi

package_system_of() {
  case "$1" in
    openshell_amd64.deb) echo "x86_64-linux" ;;
    openshell_arm64.deb) echo "aarch64-linux" ;;
    *) return 1 ;;
  esac
}

version=""
packages_json="$(jq -n --arg tag "$package_tag" '{ tag: $tag, version: "", assets: {} }')"
while read -r name; do
  if ! system="$(package_system_of "$name")"; then
    continue
  fi
  read -r hash path < <(prefetch "$PACKAGE_REPO" "$package_tag" "$name")

  control_dir="$(mktemp -d)"
  (
    cd "$control_dir"
    ar x "$path"
    tar -xOf control.tar.* ./control
  ) >"$control_dir/control"
  asset_version="$(nix_version_of_debian "$(sed -n 's/^Version: //p' "$control_dir/control")")"
  rm -rf "$control_dir"

  if [[ -n "$version" && "$version" != "$asset_version" ]]; then
    echo "assets in $package_tag disagree on the version: $version vs $asset_version" >&2
    exit 1
  fi
  version="$asset_version"

  packages_json="$(
    jq --arg system "$system" --arg asset "$name" --arg hash "$hash" \
      --arg version "$asset_version" \
      '.assets[$system] = { asset: $asset, hash: $hash } | .version = $version' <<<"$packages_json"
  )"
  echo "package $system $name → $hash" >&2
done < <(release_assets "$PACKAGE_REPO" "$package_tag" | grep -E '\.deb$')

if [[ -z "$version" ]]; then
  echo "no OpenShell .deb assets found in release $package_tag" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# Prover: one static musl tarball per Linux architecture, version from the tag.
# ---------------------------------------------------------------------------
if [[ $# -ge 2 ]]; then
  prover_tag="$2"
else
  prover_tag="$(latest_stable_tag "$PROVER_REPO")"
  if [[ -z "$prover_tag" ]]; then
    echo "no stable openshell release found for the prover" >&2
    exit 1
  fi
fi
prover_version="${prover_tag#v}"

prover_system_of() {
  case "$1" in
    openshell-prover-x86_64-unknown-linux-musl.tar.gz) echo "x86_64-linux" ;;
    openshell-prover-aarch64-unknown-linux-musl.tar.gz) echo "aarch64-linux" ;;
    *) return 1 ;;
  esac
}

prover_json="$(jq -n --arg tag "$prover_tag" --arg version "$prover_version" '{ tag: $tag, version: $version, assets: {} }')"
while read -r name; do
  if ! system="$(prover_system_of "$name")"; then
    continue
  fi
  read -r hash _ < <(prefetch "$PROVER_REPO" "$prover_tag" "$name")
  prover_json="$(
    jq --arg system "$system" --arg asset "$name" --arg hash "$hash" \
      '.assets[$system] = { asset: $asset, hash: $hash }' <<<"$prover_json"
  )"
  echo "prover $system $name → $hash" >&2
done < <(release_assets "$PROVER_REPO" "$prover_tag" | grep -E '^openshell-prover-.*\.tar\.gz$')

if [[ "$(jq '.assets | length' <<<"$prover_json")" -eq 0 ]]; then
  echo "no openshell-prover assets found in release $prover_tag" >&2
  exit 1
fi

if [[ "$prover_version" != "$version" ]]; then
  echo "note: the prover ($prover_version) does not match the CLI and gateway ($version)" >&2
fi

json="$(
  jq -n --argjson packages "$packages_json" --argjson prover "$prover_json" \
    '{ packages: $packages, prover: $prover }'
)"
jq -S . <<<"$json" >"$JSON"
echo "openshell-bin → $version ($package_tag), prover $prover_version ($prover_tag), $JSON" >&2
