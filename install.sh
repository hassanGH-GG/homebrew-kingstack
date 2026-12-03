#!/bin/bash
# Install kingstack at one exact revision, with its upstreams at their pins.
#
#   bash install.sh --ref v0.14.0      # a release tag, or a full commit sha
#   bash install.sh --ref v0.14.0 --dry-run
#   bash install.sh --bundle --ref v0.22.0
#
# It only ever installs exact revisions: a tag (refs/tags/<name>) or a
# commit sha. A branch name is refused, so two runs of the same command can
# never install different bytes. Nothing is pulled. Each install goes to a
# staging directory, is verified, gets an .install-complete marker, and only
# then is renamed into place; an existing complete copy is kept as is.
#
# Layout under ${KINGSTACK_INSTALL_ROOT:-~/.kingstack}:
#   checkout/                       kingstack (git checkout or release bundle)
#   upstreams/plugins/<pin>/        cursor/plugins at pstack-upstream.txt
#   upstreams/headroom/<pin>/       headroom at headroom-upstream.txt
# It ends with `kingstack setup` and `kingstack check --all --mode staged`.
set -euo pipefail

CUSTOM_REPO="${KINGSTACK_REPO:+1}"
KINGSTACK_REPO="${KINGSTACK_REPO:-https://github.com/hassanGH-GG/kingstack.git}"
PLUGINS_REPO="${KINGSTACK_PLUGINS_REPO:-https://github.com/cursor/plugins.git}"
RELEASE_BASE="${KINGSTACK_RELEASE_BASE_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/download}"
PUBLIC_RELEASE_REPO="${KINGSTACK_PUBLIC_RELEASE_REPO:-hassanGH-GG/homebrew-kingstack}"
PUBLIC_RELEASE_BASE="${KINGSTACK_PUBLIC_RELEASE_BASE_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/download}"
DEST="${KINGSTACK_INSTALL_ROOT:-$HOME/.kingstack}"
# The release workflow stamps the tag into its copy of this script.
REF="${KINGSTACK_REF:-v1.1.1}"
UNSTAMPED_REF="@PINNED_"
UNSTAMPED_REF="${UNSTAMPED_REF}REF@"
INSTALL_MODE="${KINGSTACK_INSTALL_MODE:-bundle}"
DRY_RUN=0
UPSTREAMS_ONLY=0

die() { echo "kingstack install: $*" >&2; exit 2; }
say() { echo "$*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --ref) REF="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --upstreams-only) UPSTREAMS_ONLY=1; shift ;;
    --bundle) INSTALL_MODE="bundle"; shift ;;
    --git) INSTALL_MODE="git"; shift ;;
    *) die "unknown argument $1" ;;
  esac
done

command -v git >/dev/null 2>&1 || die "missing git"

sha256_of_file() {
  local file="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$file" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$file" | awk '{print $1}'
  else
    return 1
  fi
}

resolve_latest_public_tag() {
  local api_url="${KINGSTACK_PUBLIC_RELEASE_API_URL:-https://api.github.com/repos/$PUBLIC_RELEASE_REPO/releases/latest}"
  command -v curl >/dev/null 2>&1 || return 1
  local json
  json="$(curl -fsSL --max-time 20 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null || true)"
  [ -n "$json" ] || return 1
  printf '%s' "$json" | tr '{},' '\n\n\n' | sed -n 's/^[[:space:]]*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1
}

# clone_at NAME URL REV DEST [tag]: exact revision only, through staging.
clone_at() {
  local name="$1" url="$2" rev="$3" dest="$4" kind="${5:-commit}"
  if [ -f "$dest/.install-complete" ]; then
    say "$name: kept $dest"
    return 0
  fi
  [ -e "$dest" ] && die "$dest exists without .install-complete; move it aside and re-run"
  if [ "$kind" = tag ] && [ -z "$(GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs "$url" "refs/tags/$rev" 2>/dev/null)" ]; then
    die "$name: $rev is not a tag on $url (a branch is never installed)"
  fi
  if [ "$DRY_RUN" = 1 ]; then
    say "$name: would clone $url at $rev into $dest"
    return 0
  fi
  local staging
  staging="$(dirname "$dest")/.$(basename "$dest").staging.$$"
  mkdir -p "$(dirname "$dest")"
  rm -rf "$staging"
  git clone --quiet --no-checkout --filter=blob:none "$url" "$staging" 2>/dev/null \
    || { rm -rf "$staging"; git clone --quiet --no-checkout "$url" "$staging"; }
  local sha
  if [ "$kind" = tag ]; then
    sha="$(git -C "$staging" rev-parse --verify --quiet "refs/tags/$rev^{commit}")" \
      || { rm -rf "$staging"; die "$name: $rev is not a tag"; }
  else
    sha="$(git -C "$staging" rev-parse --verify --quiet "$rev^{commit}")" \
      || { rm -rf "$staging"; die "$name: revision $rev not found"; }
    case "$sha" in "$rev"*) ;; *) rm -rf "$staging"; die "$name: $rev resolved to $sha" ;; esac
  fi
  git -C "$staging" -c advice.detachedHead=false checkout --quiet --detach "$sha"
  : > "$staging/.install-complete"
  mv "$staging" "$dest"
  say "$name: installed $sha at $dest"
}

install_bundle() {
  local tag="$1" dest="$2"
  case "$tag" in
    v[0-9]*) ;;
    *) die "kingstack: bundle install requires a release tag vX.Y.Z (got $tag)" ;;
  esac
  if [ -f "$dest/.install-complete" ]; then
    say "kingstack: kept $dest"
    return 0
  fi
  [ -e "$dest" ] && die "$dest exists without .install-complete; move it aside and re-run"
  local asset="kingstack-bundle-${tag}.tar.gz"
  local url_tgz="${PUBLIC_RELEASE_BASE}/${tag}/${asset}"
  local url_sha="${PUBLIC_RELEASE_BASE}/${tag}/${asset}.sha256"
  if [ "$DRY_RUN" = 1 ]; then
    say "kingstack: would download bundle $url_tgz into $dest"
    return 0
  fi
  command -v curl >/dev/null 2>&1 || die "missing curl"
  command -v tar >/dev/null 2>&1 || die "missing tar"
  local staging tmp_tgz tmp_sha want got
  mkdir -p "$(dirname "$dest")"
  staging="$(dirname "$dest")/.$(basename "$dest").staging.$$"
  tmp_tgz="$(dirname "$dest")/.${asset}.dl.$$"
  tmp_sha="$(dirname "$dest")/.${asset}.sha256.$$"
  rm -rf "$staging" "$tmp_tgz" "$tmp_sha"
  curl -fsSL --max-time 60 "$url_tgz" -o "$tmp_tgz" \
    || { rm -f "$tmp_tgz" "$tmp_sha"; die "could not download $url_tgz"; }
  curl -fsSL --max-time 30 "$url_sha" -o "$tmp_sha" \
    || { rm -f "$tmp_tgz" "$tmp_sha"; die "could not download $url_sha"; }
  want="$(awk '{print $1; exit}' "$tmp_sha" | tr -d '[:space:]')"
  got="$(sha256_of_file "$tmp_tgz" || true)"
  if [ -z "$want" ] || [ -z "$got" ] || [ "$want" != "$got" ]; then
    rm -f "$tmp_tgz" "$tmp_sha"
    die "bundle checksum mismatch for $asset ($tag)"
  fi
  mkdir -p "$staging"
  tar -xzf "$tmp_tgz" -C "$staging" || { rm -rf "$staging" "$tmp_tgz" "$tmp_sha"; die "failed to extract $asset"; }
  rm -f "$tmp_tgz" "$tmp_sha"
  [ -f "$staging/VERSION" ] || { rm -rf "$staging"; die "invalid bundle $asset: missing VERSION"; }
  printf '%s\n' "$tag" > "$staging/.release-tag"
  : > "$staging/.install-complete"
  mv "$staging" "$dest"
  say "kingstack: installed bundle $tag at $dest"
}

pin_of() { sed -n "${2:-1}p" "$1" | tr -d '[:space:]'; }

read_github_token() {
  local rt="${KINGSTACK_RUNTIME:-$HOME/.kingstack}"
  if [ -n "${KINGSTACK_GITHUB_TOKEN:-}" ]; then
    printf '%s' "$KINGSTACK_GITHUB_TOKEN" | tr -d '[:space:]'
  elif [ -n "${GH_TOKEN:-}" ]; then
    printf '%s' "$GH_TOKEN" | tr -d '[:space:]'
  elif [ -n "${GITHUB_TOKEN:-}" ]; then
    printf '%s' "$GITHUB_TOKEN" | tr -d '[:space:]'
  elif [ -f "$rt/github-token" ]; then
    head -n 1 "$rt/github-token" | tr -d '[:space:]'
  fi
}

asset_api_url() {
  local meta_json="$1" want_name="$2"
  printf '%s' "$meta_json" | tr '{},' '\n\n\n' | awk -v want="$want_name" '
    /^[[:space:]]*"url":[[:space:]]*"https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\/[0-9]+"/ {
      u=$0; sub(/^[^"]*"url":[[:space:]]*"/, "", u); sub(/".*$/, "", u); cur=u
    }
    /^[[:space:]]*"name":[[:space:]]*"/ {
      n=$0; sub(/^[^"]*"name":[[:space:]]*"/, "", n); sub(/".*$/, "", n); nm=n
    }
    nm == want && cur != "" { print cur; exit }
  '
}

download_release_assets() {
  local tag="$1" asset="$2" out_bin="$3" out_sha="$4"
  local dl_dir token="" meta_json bin_url sha_url
  dl_dir="$(dirname "$out_bin")"
  token="$(read_github_token || true)"
  if [ -n "${KINGSTACK_RELEASE_BASE_URL:-}" ]; then
    command -v curl >/dev/null 2>&1 || return 1
    curl -fsSL --max-time 30 "$RELEASE_BASE/$tag/$asset" -o "$out_bin" 2>/dev/null \
      && curl -fsSL --max-time 20 "$RELEASE_BASE/$tag/$asset.sha256" -o "$out_sha" 2>/dev/null \
      && return 0
    rm -f "$out_bin" "$out_sha"
  fi
  if [ "$INSTALL_MODE" = "bundle" ] || [ ! -d "$CHECKOUT/.git" ] || [ -z "$token" ]; then
    if command -v curl >/dev/null 2>&1; then
      if curl -fsSL --max-time 30 "$PUBLIC_RELEASE_BASE/$tag/$asset" -o "$out_bin" 2>/dev/null \
        && curl -fsSL --max-time 20 "$PUBLIC_RELEASE_BASE/$tag/$asset.sha256" -o "$out_sha" 2>/dev/null; then
        return 0
      fi
      rm -f "$out_bin" "$out_sha"
    fi
  fi
  if [ -z "${KINGSTACK_RELEASE_BASE_URL:-}" ] && command -v gh >/dev/null 2>&1; then
    local ghtmp="$dl_dir/.ghdl.$$"
    mkdir -p "$ghtmp"
    if gh release download "$tag" --repo hassanGH-GG/kingstack --pattern "$asset" --pattern "$asset.sha256" --dir "$ghtmp" >/dev/null 2>&1; then
      if [ -f "$ghtmp/$asset" ] && [ -f "$ghtmp/$asset.sha256" ]; then
        mv "$ghtmp/$asset" "$out_bin"
        mv "$ghtmp/$asset.sha256" "$out_sha"
        rm -rf "$ghtmp"
        return 0
      fi
    fi
    rm -rf "$ghtmp"
  fi
  command -v curl >/dev/null 2>&1 || return 1
  if [ -z "${KINGSTACK_RELEASE_BASE_URL:-}" ] && [ -n "$token" ]; then
    meta_json="$(curl -fsSL --max-time 20 \
      -H "Authorization: Bearer $token" \
      -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/hassanGH-GG/kingstack/releases/tags/$tag" 2>/dev/null || true)"
    if [ -n "$meta_json" ]; then
      bin_url="$(asset_api_url "$meta_json" "$asset" || true)"
      sha_url="$(asset_api_url "$meta_json" "$asset.sha256" || true)"
      if [ -n "$bin_url" ] && [ -n "$sha_url" ]; then
        curl -fsSL --max-time 30 -H "Authorization: Bearer $token" -H "Accept: application/octet-stream" "$bin_url" -o "$out_bin" 2>/dev/null \
          && curl -fsSL --max-time 20 -H "Authorization: Bearer $token" -H "Accept: application/octet-stream" "$sha_url" -o "$out_sha" 2>/dev/null \
          && return 0
        rm -f "$out_bin" "$out_sha"
      fi
    fi
  fi
  curl -fsSL --max-time 30 "$PUBLIC_RELEASE_BASE/$tag/$asset" -o "$out_bin" 2>/dev/null \
    && curl -fsSL --max-time 20 "$PUBLIC_RELEASE_BASE/$tag/$asset.sha256" -o "$out_sha" 2>/dev/null \
    && return 0
  rm -f "$out_bin" "$out_sha"
  curl -fsSL --max-time 20 "$RELEASE_BASE/$tag/$asset" -o "$out_bin" 2>/dev/null \
    && curl -fsSL --max-time 20 "$RELEASE_BASE/$tag/$asset.sha256" -o "$out_sha" 2>/dev/null
}

# Download a prebuilt release binary when installing a version tag; fall back
# cleanly to cargo build --release (or an existing binary) when offline or absent.
try_download_binary() {
  [ -z "${KINGSTACK_NO_BINARY_DOWNLOAD:-}" ] || return 0
  local dl_ref="$REF"
  if [ "$dl_ref" = "$UNSTAMPED_REF" ] || [ -z "$dl_ref" ]; then
    if [ -f "$CHECKOUT/.release-tag" ]; then
      dl_ref="$(tr -d '[:space:]' < "$CHECKOUT/.release-tag")"
    elif [ -f "$CHECKOUT/VERSION" ]; then
      dl_ref="v$(tr -d '[:space:]' < "$CHECKOUT/VERSION")"
    fi
  fi
  case "$dl_ref" in
    v[0-9]*) ;;
    *) return 0 ;;
  esac
  case "$KINGSTACK_REPO" in
    file://*)
      if [ -z "${KINGSTACK_RELEASE_BASE_URL:-}" ] && [ -z "${KINGSTACK_PUBLIC_RELEASE_BASE_URL:-}" ]; then
        return 0
      fi
      ;;
  esac
  local os arch asset bin_name
  os="$(uname -s 2>/dev/null || true)"
  arch="$(uname -m 2>/dev/null || true)"
  case "${os}:${arch}" in
    Darwin:arm64|Darwin:aarch64) asset="kingstack-darwin-arm64"; bin_name="kingstack" ;;
    Darwin:x86_64) asset="kingstack-darwin-x86_64"; bin_name="kingstack" ;;
    Linux:x86_64|Linux:amd64) asset="kingstack-linux-x86_64"; bin_name="kingstack" ;;
    Linux:aarch64|Linux:arm64) asset="kingstack-linux-aarch64"; bin_name="kingstack" ;;
    MINGW*:x86_64|MSYS*:x86_64|CYGWIN*:x86_64) asset="kingstack-windows-x86_64.exe"; bin_name="kingstack.exe" ;;
    *) return 0 ;;
  esac
  local dest_bin="$CHECKOUT/target/release/$bin_name"
  local tag_file="$CHECKOUT/target/release/.release-tag"
  if [ -x "$dest_bin" ] && [ -f "$tag_file" ] && [ "$(tr -d '[:space:]' < "$tag_file")" = "$dl_ref" ]; then
    return 0
  fi
  mkdir -p "$DEST"
  local tmp_bin tmp_sha want got
  tmp_bin="$DEST/.${bin_name}.download.$$"
  tmp_sha="$DEST/.${bin_name}.sha256.$$"
  if ! download_release_assets "$dl_ref" "$asset" "$tmp_bin" "$tmp_sha"; then
    rm -f "$tmp_bin" "$tmp_sha"
    return 0
  fi
  want="$(awk '{print $1; exit}' "$tmp_sha" | tr -d '[:space:]')"
  got="$(sha256_of_file "$tmp_bin" || true)"
  if [ -z "$got" ]; then
    rm -f "$tmp_bin" "$tmp_sha"
    return 0
  fi
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    rm -f "$tmp_bin" "$tmp_sha"
    say "kingstack: binary checksum mismatch for $asset ($dl_ref); falling back to local build"
    return 0
  fi
  mkdir -p "$CHECKOUT/target/release"
  chmod 0755 "$tmp_bin"
  if [ "$bin_name" = "kingstack.exe" ] && [ -e "$dest_bin" ]; then
    rm -f "${dest_bin}.old"
    mv -f "$dest_bin" "${dest_bin}.old" 2>/dev/null || true
  fi
  mv -f "$tmp_bin" "$dest_bin"
  printf '%s\n' "$dl_ref" > "$tag_file"
  rm -f "$tmp_sha"
  say "kingstack: installed prebuilt $asset ($dl_ref)"
}

CHECKOUT="$DEST/checkout"
if [ "$UPSTREAMS_ONLY" = 1 ]; then
  CHECKOUT="${KINGSTACK_ROOT:-$CHECKOUT}"
else
  if [ "$REF" = "$UNSTAMPED_REF" ] || [ -z "$REF" ]; then
    if [ "$INSTALL_MODE" = "bundle" ] || [ -z "$CUSTOM_REPO" ]; then
      latest_tag="$(resolve_latest_public_tag || true)"
      if [ -n "$latest_tag" ]; then
        REF="$latest_tag"
      fi
    fi
  fi
  if [ "$REF" = "$UNSTAMPED_REF" ] || [ -z "$REF" ]; then
    die "pass --ref <tag> (for example v0.14.0) or a full 40-character commit sha"
  fi
  if printf '%s' "$REF" | grep -Eq '^[0-9a-f]{40}$'; then
    [ "$INSTALL_MODE" = "bundle" ] && die "bundle mode requires a release tag vX.Y.Z, not a commit sha"
    clone_at kingstack "$KINGSTACK_REPO" "$REF" "$CHECKOUT"
  elif [ "$INSTALL_MODE" = "bundle" ]; then
    install_bundle "$REF" "$CHECKOUT"
  elif [ "$INSTALL_MODE" = "git" ] || [ -n "$CUSTOM_REPO" ]; then
    clone_at kingstack "$KINGSTACK_REPO" "$REF" "$CHECKOUT" tag
  else
    case "$REF" in
      v[0-9]*)
        if [ -n "$(GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs "$KINGSTACK_REPO" "refs/tags/$REF" 2>/dev/null || true)" ]; then
          clone_at kingstack "$KINGSTACK_REPO" "$REF" "$CHECKOUT" tag
        else
          install_bundle "$REF" "$CHECKOUT"
        fi
        ;;
      *)
        clone_at kingstack "$KINGSTACK_REPO" "$REF" "$CHECKOUT" tag
        ;;
    esac
  fi
fi

if [ ! -f "$CHECKOUT/pstack-upstream.txt" ]; then
  [ "$DRY_RUN" = 1 ] && { say "upstreams: pins are read from the checkout after it is installed"; exit 0; }
  die "$CHECKOUT has no pstack-upstream.txt"
fi
PLUGINS_PIN="$(pin_of "$CHECKOUT/pstack-upstream.txt")"
HEADROOM_PIN="$(pin_of "$CHECKOUT/headroom-upstream.txt")"
HEADROOM_REPO="${KINGSTACK_HEADROOM_REPO:-$(pin_of "$CHECKOUT/headroom-upstream.txt" 2)}"
clone_at plugins "$PLUGINS_REPO" "$PLUGINS_PIN" "$DEST/upstreams/plugins/$PLUGINS_PIN"
clone_at headroom "$HEADROOM_REPO" "$HEADROOM_PIN" "$DEST/upstreams/headroom/$HEADROOM_PIN"

if [ "$DRY_RUN" = 1 ]; then
  say "would run: $CHECKOUT/scripts/kingstack setup --root $CHECKOUT, then check --all --mode staged"
  say "dry run: nothing written"
  exit 0
fi
try_download_binary
[ "$UPSTREAMS_ONLY" = 1 ] && exit 0
"$CHECKOUT/scripts/kingstack" setup --root "$CHECKOUT"
"$CHECKOUT/scripts/kingstack" check --all --mode staged
say "installed: put ~/.local/bin on PATH, then follow each agent's next: line above"
