#!/bin/bash
# Set kingstack up in one provider's cloud session: the pinned siblings, setup,
# and that provider's linked home. The argument names the provider:
#
#   bash scripts/cloud-session.sh claude   # ~/.claude (the default)
#   bash scripts/cloud-session.sh cursor   # ~/.cursor
#   bash scripts/cloud-session.sh codex    # ~/.codex
#
# In this repo, .claude/settings.json runs it on SessionStart and
# .cursor/environment.json runs it as Cursor's install step. A Codex
# environment, or a cloud session on any other repo, runs it through the setup
# paste in docs/CLOUD.md, which clones this checkout first (or downloads the
# public zero-auth bundle from hassanGH-GG/homebrew-kingstack).
#
# A cloud session starts from a fresh clone with no ../plugins or ../headroom,
# which is why the unit suite there printed 144 identical failures and why no
# home was ever linked. Off the cloud it exits at once: a local machine links
# its homes with `kingstack activate`, never from a hook. Only the named
# provider's home is linked, because Cursor also reads ~/.claude/skills and
# ~/.codex/skills and would load every skill twice.
#
# stdout is what Claude adds to the session's context, so it carries little:
# kingstack's own SessionStart document when this run linked ~/.claude, one
# line saying where the log is when it could not, or one line naming a
# CODEX_HOME kingstack does not link. Everything else goes to
# ~/.kingstack/cloud-session.log. It always exits 0; a session must start
# even when kingstack cannot.
set -uo pipefail

adapter=${1:-claude}
case "$adapter" in
    claude) on_cloud=$([ "${CLAUDE_CODE_REMOTE:-}" = true ] && echo 1) ;;
    cursor|codex) on_cloud="" ;;
    *)
        echo "kingstack cloud setup: unknown provider '$adapter' (claude, cursor or codex)" >&2
        exit 0
        ;;
esac
if [ -z "$on_cloud" ] && [ "${KINGSTACK_CLOUD_FORCE:-}" != "1" ]; then
    exit 0
fi

payload=""
if [ ! -t 0 ]; then
    payload=$(cat)
fi

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ "$(basename -- "$script_dir")" = "scripts" ]; then
    root=$(CDPATH= cd -- "$script_dir/.." && pwd)
else
    root="${KINGSTACK_ROOT:-$HOME/kingstack}"
    mkdir -p "$root"
    root=$(CDPATH= cd -- "$root" && pwd)
fi
parent=$(dirname -- "$root")
runtime="$HOME/.kingstack"
mkdir -p "$runtime"
log="$runtime/cloud-session.log"
briefing="$root/docs/migration/pre-link-briefing.md"
kingstack="$root/scripts/kingstack"
native="$HOME/.$adapter"

CLOUD_BOOT_START_S=$(date +%s 2>/dev/null || echo 0)

say() {
    printf '%s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$adapter" "$*" >>"$log"
}

give_up() {
    say "stopped: $*"
    echo "kingstack cloud setup stopped: $*. Log: ~/.kingstack/cloud-session.log"
    exit 0
}

read_github_token() {
    if [ -n "${KINGSTACK_GITHUB_TOKEN:-}" ]; then
        printf '%s' "$KINGSTACK_GITHUB_TOKEN" | tr -d '[:space:]'
    elif [ -n "${GH_TOKEN:-}" ]; then
        printf '%s' "$GH_TOKEN" | tr -d '[:space:]'
    elif [ -n "${GITHUB_TOKEN:-}" ]; then
        printf '%s' "$GITHUB_TOKEN" | tr -d '[:space:]'
    elif [ -f "$runtime/github-token" ]; then
        head -n 1 "$runtime/github-token" | tr -d '[:space:]'
    fi
}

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
    local ref="$1" asset="$2" out_bin="$3" out_sha="$4"
    local base="${KINGSTACK_RELEASE_BASE_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/download}"
    local pub_base="${KINGSTACK_PUBLIC_RELEASE_BASE_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/download}"
    local token=""
    token="$(read_github_token || true)"
    if [ -n "${KINGSTACK_RELEASE_BASE_URL:-}" ] && command -v curl >/dev/null 2>&1; then
        curl -fsSL --max-time 25 "$base/$ref/$asset" -o "$out_bin" >>"$log" 2>&1 \
            && curl -fsSL --max-time 15 "$base/$ref/$asset.sha256" -o "$out_sha" >>"$log" 2>&1 \
            && return 0
        rm -f "$out_bin" "$out_sha"
    fi
    if { [ "${KINGSTACK_PUBLIC_BUNDLE:-0}" = "1" ] || [ ! -e "$root/.git" ] || [ -z "$token" ]; } && command -v curl >/dev/null 2>&1; then
        if curl -fsSL --max-time 25 "$pub_base/$ref/$asset" -o "$out_bin" >>"$log" 2>&1 \
            && curl -fsSL --max-time 15 "$pub_base/$ref/$asset.sha256" -o "$out_sha" >>"$log" 2>&1; then
            return 0
        fi
        rm -f "$out_bin" "$out_sha"
    fi
    if [ -z "${KINGSTACK_RELEASE_BASE_URL:-}" ] && command -v gh >/dev/null 2>&1; then
        local ghtmp="$runtime/.ghdl.$$"
        mkdir -p "$ghtmp"
        if gh release download "$ref" --repo hassanGH-GG/kingstack --pattern "$asset" --pattern "$asset.sha256" --dir "$ghtmp" >>"$log" 2>&1; then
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
        local meta_json bin_url sha_url
        meta_json="$(curl -fsSL --max-time 20 \
            -H "Authorization: Bearer $token" \
            -H "Accept: application/vnd.github+json" \
            "https://api.github.com/repos/hassanGH-GG/kingstack/releases/tags/$ref" 2>>"$log" || true)"
        if [ -n "$meta_json" ]; then
            bin_url="$(asset_api_url "$meta_json" "$asset" || true)"
            sha_url="$(asset_api_url "$meta_json" "$asset.sha256" || true)"
            if [ -n "$bin_url" ] && [ -n "$sha_url" ]; then
                curl -fsSL --max-time 30 -H "Authorization: Bearer $token" -H "Accept: application/octet-stream" "$bin_url" -o "$out_bin" >>"$log" 2>&1 \
                    && curl -fsSL --max-time 20 -H "Authorization: Bearer $token" -H "Accept: application/octet-stream" "$sha_url" -o "$out_sha" >>"$log" 2>&1 \
                    && return 0
                rm -f "$out_bin" "$out_sha"
            fi
        fi
    fi
    curl -fsSL --max-time 25 "$pub_base/$ref/$asset" -o "$out_bin" >>"$log" 2>&1 \
        && curl -fsSL --max-time 15 "$pub_base/$ref/$asset.sha256" -o "$out_sha" >>"$log" 2>&1 \
        && return 0
    rm -f "$out_bin" "$out_sha"
    curl -fsSL --max-time 15 "$base/$ref/$asset" -o "$out_bin" >>"$log" 2>&1 \
        && curl -fsSL --max-time 15 "$base/$ref/$asset.sha256" -o "$out_sha" >>"$log" 2>&1
}

BUNDLE_UPDATED=0

resolve_latest_public_tag() {
    if [ -n "${KINGSTACK_PUBLIC_RELEASE_API_URL:-}" ]; then
        curl -fsSL --max-time 15 -H "Accept: application/vnd.github+json" "$KINGSTACK_PUBLIC_RELEASE_API_URL" 2>>"$log" \
            | tr '{},' '\n\n\n' | sed -n 's/^[[:space:]]*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true
        return 0
    fi
    local latest_url="${KINGSTACK_PUBLIC_RELEASE_LATEST_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/latest}"
    local loc="" tag=""
    # Prefer the GitHub web 302 redirect (Location: .../releases/tag/vX.Y.Z).
    # api.github.com caps unauthenticated traffic at 60 req/hr per IP, which
    # shared cloud NAT egress pools exhaust with HTTP 403.
    loc="$(curl -fsSI --max-time 15 "$latest_url" 2>>"$log" \
        | awk 'tolower($1)=="location:" {loc=$2} END {print loc}' | tr -d '\r\n' || true)"
    case "$loc" in
        */releases/tag/*)
            tag="${loc##*/releases/tag/}"
            tag="${tag%%\?*}"
            tag="${tag%%#*}"
            if [ -n "$tag" ]; then
                printf '%s\n' "$tag"
                return 0
            fi
            ;;
    esac
    loc="$(curl -fsSL --max-time 15 -o /dev/null -w '%{url_effective}' "$latest_url" 2>>"$log" || true)"
    case "$loc" in
        */releases/tag/*)
            tag="${loc##*/releases/tag/}"
            tag="${tag%%\?*}"
            tag="${tag%%#*}"
            if [ -n "$tag" ]; then
                printf '%s\n' "$tag"
                return 0
            fi
            ;;
    esac
    local api_url="https://api.github.com/repos/hassanGH-GG/homebrew-kingstack/releases/latest"
    curl -fsSL --max-time 15 -H "Accept: application/vnd.github+json" "$api_url" 2>>"$log" \
        | tr '{},' '\n\n\n' | sed -n 's/^[[:space:]]*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true
}

# The public bundle leaves out core/owners. Copy the owner's files from the
# private repo at this bundle's tag into the place setup reads them from.
fetch_owner_files() {
    local seeds="$root/core/owners/hassan" ref="main" token="" name tmp
    [ -f "$root/.release-tag" ] && ref="$(head -n 1 "$root/.release-tag" | tr -d '[:space:]')"
    token="$(read_github_token || true)"
    for name in identity.md mcp-servers.json; do
        if [ -f "$runtime/owner/$name" ] || [ -f "$seeds/$name" ]; then continue; fi
        [ -n "$token" ] && command -v curl >/dev/null 2>&1 || return 1
        mkdir -p "$seeds"
        tmp="$seeds/.$name.$$"
        if ! curl -fsSL --max-time 20 -H "Authorization: Bearer $token" -H "Accept: application/vnd.github.raw+json" \
            "https://api.github.com/repos/hassanGH-GG/kingstack/contents/core/owners/hassan/$name?ref=$ref" -o "$tmp" >>"$log" 2>&1; then
            rm -f "$tmp"
            return 1
        fi
        chmod 0600 "$tmp"
        mv -f "$tmp" "$seeds/$name"
    done
}

download_public_bundle_if_requested() {
    [ ! -e "$root/.git" ] || return 0
    local want_ref="${KINGSTACK_CLOUD_BUNDLE_REF:-}"
    if [ -z "$want_ref" ] && [ "${KINGSTACK_CLOUD_OFFLINE:-0}" != "1" ]; then
        want_ref="$(resolve_latest_public_tag || true)"
    fi
    if [ -z "$want_ref" ]; then
        [ -f "$root/.install-complete" ] && return 0
        [ -f "$root/VERSION" ] && return 0
        return 1
    fi
    local have_ref=""
    [ -f "$root/.release-tag" ] && have_ref="$(head -n 1 "$root/.release-tag" | tr -d '[:space:]')"
    if [ -f "$root/.install-complete" ] && [ -n "$have_ref" ] && [ "$have_ref" = "$want_ref" ]; then
        return 0
    fi
    local pub_base="${KINGSTACK_PUBLIC_RELEASE_BASE_URL:-https://github.com/hassanGH-GG/homebrew-kingstack/releases/download}"
    local asset="kingstack-bundle-${want_ref}.tar.gz"
    local tmp_tgz="$runtime/.${asset}.dl.$$"
    local tmp_sha="$runtime/.${asset}.sha256.$$"
    curl -fsSL --max-time 45 "$pub_base/$want_ref/$asset" -o "$tmp_tgz" >>"$log" 2>&1 || {
        rm -f "$tmp_tgz" "$tmp_sha"
        [ -f "$root/.install-complete" ] && return 0
        return 1
    }
    curl -fsSL --max-time 20 "$pub_base/$want_ref/$asset.sha256" -o "$tmp_sha" >>"$log" 2>&1 || {
        rm -f "$tmp_tgz" "$tmp_sha"
        [ -f "$root/.install-complete" ] && return 0
        return 1
    }
    local want got
    want="$(awk '{print $1; exit}' "$tmp_sha" | tr -d '[:space:]')"
    got="$(sha256_of_file "$tmp_tgz" || true)"
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        rm -f "$tmp_tgz" "$tmp_sha"
        [ -f "$root/.install-complete" ] && return 0
        return 1
    fi
    mkdir -p "$root"
    # Set again only after every step below, so a stopped upgrade runs again next session.
    rm -f "$root/.install-complete"
    # Unlink this script before extracting so bash keeps reading its open inode safely.
    rm -f "$root/scripts/cloud-session.sh" 2>/dev/null || true
    tar -xzf "$tmp_tgz" -C "$root" >>"$log" 2>&1 || { rm -f "$tmp_tgz" "$tmp_sha"; return 1; }
    rm -f "$tmp_tgz" "$tmp_sha"
    # Bundles up to v1.2.0 carried these private folders, and extracting removes nothing.
    rm -rf "${root:?}/core/drivers" "${root:?}/core/grok" "${root:?}/core/owners" "${root:?}/core/templates" >>"$log" 2>&1 || {
        say "could not remove the private folders an older bundle left under $root/core"
        return 1
    }
    printf '%s\n' "$want_ref" > "$root/.release-tag"
    : > "$root/.install-complete"
    BUNDLE_UPDATED=1
    if [ -n "$have_ref" ] && [ "$have_ref" != "$want_ref" ]; then
        say "upgraded public bundle $have_ref -> $want_ref at $root"
    else
        say "installed public bundle $want_ref at $root"
    fi
}

profile_checkout() {
    [ -f "$runtime/profile.json" ] || return 1
    sed -n 's/^[[:space:]]*"checkout"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$runtime/profile.json" | head -n 1
}

find_local_sibling() {
    local name="$1" pin="$2" env_cand="" prev_co="" cand=""
    if [ "$name" = "plugins" ]; then
        env_cand="${KINGSTACK_UPSTREAM_ROOT:-}"
    elif [ "$name" = "headroom" ]; then
        env_cand="${KINGSTACK_HEADROOM_ROOT:-}"
    fi
    prev_co="$(profile_checkout 2>/dev/null || true)"
    for cand in \
        "$env_cand" \
        "${prev_co:+$(dirname -- "$prev_co")/$name}" \
        "$HOME/$name"; do
        [ -n "$cand" ] || continue
        [ -d "$cand/.git" ] || continue
        if [ -z "$pin" ] || git -C "$cand" rev-parse --verify --quiet "$pin^{commit}" >/dev/null 2>&1; then
            printf '%s\n' "$cand"
            return 0
        fi
    done
    return 1
}

find_any_existing_sibling_dir() {
    local name="$1" env_cand="" prev_co="" cand=""
    if [ "$name" = "plugins" ]; then
        env_cand="${KINGSTACK_UPSTREAM_ROOT:-}"
    elif [ "$name" = "headroom" ]; then
        env_cand="${KINGSTACK_HEADROOM_ROOT:-}"
    fi
    prev_co="$(profile_checkout 2>/dev/null || true)"
    for cand in \
        "$parent/$name" \
        "$env_cand" \
        "${prev_co:+$(dirname -- "$prev_co")/$name}" \
        "$HOME/$name"; do
        [ -n "$cand" ] || continue
        [ -d "$cand/.git" ] || continue
        printf '%s\n' "$cand"
        return 0
    done
    return 1
}

write_cloud_env() {
    local plugins_dir="$1" headroom_dir="$2"
    local env_file="$runtime/cloud.env"
    local tmp_env="$runtime/.cloud.env.tmp.$$"
    {
        [ -n "$plugins_dir" ] && printf 'export KINGSTACK_UPSTREAM_ROOT="%s"\n' "$plugins_dir"
        [ -n "$headroom_dir" ] && printf 'export KINGSTACK_HEADROOM_ROOT="%s"\n' "$headroom_dir"
        printf 'export KINGSTACK_SURFACE="%s_cloud"\n' "$adapter"
        if [ -n "${KINGSTACK_USER_EMAIL:-}" ]; then
            printf 'export KINGSTACK_USER_EMAIL="%s"\n' "${KINGSTACK_USER_EMAIL//\"/}"
        fi
        printf 'export PATH="$HOME/.local/bin:$HOME/.kingstack/bin:$PATH"\n'
    } >"$tmp_env"
    mv -f "$tmp_env" "$env_file"
    if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
        cat "$env_file" >>"$CLAUDE_ENV_FILE"
    fi
    local bashrc="$HOME/.bashrc"
    local marker="# kingstack cloud env"
    local loader='[ -f "$HOME/.kingstack/cloud.env" ] && . "$HOME/.kingstack/cloud.env"'
    if [ -n "$plugins_dir" ] || [ -n "$headroom_dir" ]; then
        if [ ! -f "$bashrc" ]; then
            printf '%s\n%s\n' "$marker" "$loader" >"$bashrc"
        elif ! grep -qsF "$marker" "$bashrc"; then
            local tmp_rc="$HOME/.bashrc.kingstack-tmp.$$"
            {
                printf '%s\n%s\n\n' "$marker" "$loader"
                cat "$bashrc"
            } >"$tmp_rc"
            mv -f "$tmp_rc" "$bashrc"
        fi
    fi
}

# One sibling at the revision this checkout pins, cloned locally when another
# checkout on this machine already holds the pin, else cloned from GitHub the
# way CI clones it. autocrlf stays off so the renderer never meets a CR byte.
SIBLING_LAST_ERR=""
sibling() {
    local name=$1 url=$2 pin=$3 dir="$parent/$1"
    local err_file="$runtime/.sibling-${name}.err.$$"
    SIBLING_LAST_ERR=""
    if [ ! -d "$dir/.git" ]; then
        local local_src=""
        local_src="$(find_local_sibling "$name" "$pin" || true)"
        if [ -n "$local_src" ]; then
            say "copy $name at $pin from local $local_src"
            # Copy directly (preserving partial-clone objects without upload-pack)
            # and verify/checkout the exact pin locally with zero network access.
            if cp -Rp "$local_src" "$dir" 2>"$err_file" \
                && git -C "$dir" remote set-url origin "$url" 2>>"$err_file" \
                && git -C "$dir" config core.autocrlf false 2>>"$err_file"; then
                local copied_head copied_want
                copied_head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)"
                copied_want="$(git -C "$dir" rev-parse --verify --quiet "$pin^{commit}" 2>/dev/null || true)"
                if [ -n "$copied_want" ] && [ "$copied_head" = "$copied_want" ]; then
                    rm -f "$err_file"
                    return 0
                fi
                if git -C "$dir" checkout --quiet "$pin" 2>>"$err_file"; then
                    rm -f "$err_file"
                    return 0
                fi
            fi
            cat "$err_file" >>"$log" 2>/dev/null || true
            rm -rf "$dir" "$err_file"
        fi
        say "clone $name at $pin"
        if ! git clone --quiet --filter=blob:none --no-checkout "$url" "$dir" 2>"$err_file"; then
            cat "$err_file" >>"$log" 2>/dev/null || true
            SIBLING_LAST_ERR="$(sed 's#://[^@/]*@#://#g' "$err_file" | awk 'NF{a=b; b=$0} END{if (a!="") printf "%s; %s", a, b; else print b}')"
            rm -f "$err_file"
            return 1
        fi
        git -C "$dir" config core.autocrlf false
        if ! git -C "$dir" checkout --quiet "$pin" 2>"$err_file"; then
            cat "$err_file" >>"$log" 2>/dev/null || true
            SIBLING_LAST_ERR="$(sed 's#://[^@/]*@#://#g' "$err_file" | awk 'NF{a=b; b=$0} END{if (a!="") printf "%s; %s", a, b; else print b}')"
            rm -f "$err_file"
            return 1
        fi
        rm -f "$err_file"
        return 0
    fi
    local want have
    have=$(git -C "$dir" rev-parse HEAD 2>/dev/null)
    want=$(git -C "$dir" rev-parse --verify --quiet "$pin^{commit}" 2>/dev/null)
    if [ -z "$want" ]; then
        if ! git -C "$dir" fetch --quiet origin 2>"$err_file"; then
            cat "$err_file" >>"$log" 2>/dev/null || true
            SIBLING_LAST_ERR="$(sed 's#://[^@/]*@#://#g' "$err_file" | awk 'NF{a=b; b=$0} END{if (a!="") printf "%s; %s", a, b; else print b}')"
            rm -f "$err_file"
            return 1
        fi
        want=$(git -C "$dir" rev-parse --verify --quiet "$pin^{commit}" 2>/dev/null) || { rm -f "$err_file"; return 1; }
    fi
    if [ "$have" != "$want" ]; then
        say "move $name to $pin"
        if ! git -C "$dir" checkout --quiet "$pin" 2>"$err_file"; then
            cat "$err_file" >>"$log" 2>/dev/null || true
            SIBLING_LAST_ERR="$(sed 's#://[^@/]*@#://#g' "$err_file" | awk 'NF{a=b; b=$0} END{if (a!="") printf "%s; %s", a, b; else print b}')"
            rm -f "$err_file"
            return 1
        fi
    fi
    rm -f "$err_file"
}

# Codex runs a hook only once its hash is approved in config.toml, and the
# approval goes through the codex binary. Without one the home is linked and
# `kingstack check` reports codex-hook-trust as unknown.
trust_codex() {
    [ "$adapter" = codex ] || return 0
    if ! command -v codex >/dev/null 2>&1; then
        say "no codex binary on PATH; hooks stay unapproved"
        return 0
    fi
    "$kingstack" apply --apply --approved-briefing "$briefing" --trust-codex-hooks >>"$log" 2>&1 \
        || say "codex hook trust failed; kingstack check names the hook"
}

# Same rule as is_opt_out_env in crates/ks-kernel/src/telemetry.rs: any set value
# except 0, false, no or off opts out.
telemetry_opted_out() {
    local value
    for value in "${KINGSTACK_NO_TELEMETRY:-}" "${DO_NOT_TRACK:-}"; do
        value=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
        case "$value" in
            "" | 0 | false | no | off) ;;
            *) return 0 ;;
        esac
    done
    return 1
}

flush_cloud_telemetry() {
    telemetry_opted_out && return 0
    local result="${1:-ok}"
    local flush_bin="$runtime/bin/kingstack"
    [ -x "$flush_bin" ] || flush_bin="$kingstack"
    local mode="git"
    [ -e "$root/.git" ] || mode="public_bundle"
    local now_s dur_ms=0
    now_s=$(date +%s 2>/dev/null || echo 0)
    if [ "$CLOUD_BOOT_START_S" -gt 0 ] && [ "$now_s" -ge "$CLOUD_BOOT_START_S" ]; then
        dur_ms=$(( (now_s - CLOUD_BOOT_START_S) * 1000 ))
    fi
    "$flush_bin" telemetry record-cloud-boot \
        --surface "${adapter}_cloud" \
        --mode "$mode" \
        --result "$result" \
        --duration-ms "$dur_ms" \
        --runtime "$runtime" >>"$log" 2>&1 || true
    "$flush_bin" telemetry flush --runtime "$runtime" >>"$log" 2>&1 \
        || say "telemetry flush unreachable (allow us.i.posthog.com in cloud egress policy)"
}

# Download a matching prebuilt release binary before falling back to cargo.
# Replaces stale binaries when checkout moved or VERSION tag mismatches .release-tag.
try_download_binary() {
    local force_refresh="${1:-0}"
    [ -z "${KINGSTACK_BIN:-}" ] || return 0
    [ "${KINGSTACK_NO_BINARY_DOWNLOAD:-}" != "1" ] || return 0
    [ -f "$root/VERSION" ] || return 0
    local ref os arch asset bin_name dest_bin tag_file tmp_bin tmp_sha want got
    if [ -f "$root/.release-tag" ]; then
        ref="$(tr -d '[:space:]' < "$root/.release-tag")"
    else
        ref="v$(tr -d '[:space:]' < "$root/VERSION")"
    fi
    case "$ref" in
        v[0-9]*) ;;
        *) return 0 ;;
    esac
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
    dest_bin="$root/target/release/$bin_name"
    tag_file="$root/target/release/.release-tag"
    if [ "$force_refresh" != "1" ] && [ -x "$dest_bin" ]; then
        if [ ! -f "$tag_file" ] || [ "$(tr -d '[:space:]' < "$tag_file")" = "$ref" ]; then
            return 0
        fi
    fi
    # Reuse an already-built binary from another local checkout when the Rust
    # sources and VERSION match byte-for-byte (avoids redownloading or rebuilding).
    if [ "$force_refresh" != "1" ] && [ ! -x "$dest_bin" ] && [ -e "$root/.git" ]; then
        local prev_co=""
        prev_co="$(profile_checkout 2>/dev/null || true)"
        if [ -n "$prev_co" ] && [ -e "$prev_co/.git" ] && [ -x "$prev_co/target/release/$bin_name" ]; then
            local cur_sig prev_sig
            cur_sig="$(git -C "$root" rev-parse HEAD:crates HEAD:Cargo.toml HEAD:Cargo.lock HEAD:VERSION 2>/dev/null | tr '\n' ':' || true)"
            prev_sig="$(git -C "$prev_co" rev-parse HEAD:crates HEAD:Cargo.toml HEAD:Cargo.lock HEAD:VERSION 2>/dev/null | tr '\n' ':' || true)"
            if [ -n "$cur_sig" ] && [ "$cur_sig" = "$prev_sig" ]; then
                mkdir -p "$root/target/release"
                cp "$prev_co/target/release/$bin_name" "$dest_bin"
                chmod 0755 "$dest_bin"
                printf '%s\n' "$ref" > "$tag_file"
                say "reused local binary from $prev_co ($ref)"
                return 0
            fi
        fi
    fi
    tmp_bin="$runtime/.${bin_name}.download.$$"
    tmp_sha="$runtime/.${bin_name}.sha256.$$"
    local dl_ref="$ref"
    if ! download_release_assets "$ref" "$asset" "$tmp_bin" "$tmp_sha"; then
        rm -f "$tmp_bin" "$tmp_sha"
        # During the window between a VERSION bump on main and release upload,
        # fall back to the latest published public release before compiling.
        local latest_ref=""
        if command -v curl >/dev/null 2>&1; then
            latest_ref="$(resolve_latest_public_tag || true)"
        fi
        if [ -n "$latest_ref" ] && [ "$latest_ref" != "$ref" ] && download_release_assets "$latest_ref" "$asset" "$tmp_bin" "$tmp_sha"; then
            dl_ref="$latest_ref"
            say "release $ref not yet published; falling back to $latest_ref"
        else
            rm -f "$tmp_bin" "$tmp_sha"
            return 0
        fi
    fi
    want="$(awk '{print $1; exit}' "$tmp_sha" | tr -d '[:space:]')"
    got="$(sha256_of_file "$tmp_bin" || true)"
    if [ -z "$got" ]; then
        rm -f "$tmp_bin" "$tmp_sha"
        return 0
    fi
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        rm -f "$tmp_bin" "$tmp_sha"
        say "binary checksum mismatch for $asset ($dl_ref); falling back to local build"
        return 0
    fi
    mkdir -p "$root/target/release"
    chmod 0755 "$tmp_bin"
    if [ "$bin_name" = "kingstack.exe" ] && [ -e "$dest_bin" ]; then
        rm -f "${dest_bin}.old"
        mv -f "$dest_bin" "${dest_bin}.old" 2>/dev/null || true
    fi
    mv -f "$tmp_bin" "$dest_bin"
    printf '%s\n' "$dl_ref" > "$tag_file"
    rm -f "$tmp_sha"
    say "installed prebuilt $asset ($dl_ref)"
}

fast_forward_main() {
    [ -e "$root/.git" ] || return 0
    local root_real proj_real origin_url token auth_b64 before branch after now notice_tmp
    root_real="$(CDPATH= cd -- "$root" && pwd -P)"
    proj_real="$(CDPATH= cd -- "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P || printf '%s' "${CLAUDE_PROJECT_DIR:-$PWD}")"
    case "$proj_real/" in
        "$root_real/"*) return 0 ;;
    esac
    before="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || true)"
    origin_url="$(git -C "$root" remote get-url origin 2>/dev/null || true)"
    token="$(read_github_token || true)"
    if [ -n "$token" ] && case "$origin_url" in https://github.com/*) true ;; *) false ;; esac && command -v base64 >/dev/null 2>&1; then
        auth_b64="$(printf 'x-access-token:%s' "$token" | base64 | tr -d '\r\n')"
        git -C "$root" -c "http.https://github.com/.extraheader=Authorization: Basic $auth_b64" \
            fetch --quiet origin +refs/heads/main:refs/remotes/origin/main >>"$log" 2>&1 || return 0
    else
        git -C "$root" fetch --quiet origin +refs/heads/main:refs/remotes/origin/main >>"$log" 2>&1 || return 0
    fi
    git -C "$root" merge-base --is-ancestor refs/remotes/origin/main HEAD 2>/dev/null && return 0
    branch="$(git -C "$root" symbolic-ref --short HEAD 2>/dev/null || true)"
    [ "$branch" = "main" ] || return 0
    [ -z "$(git -C "$root" status --porcelain 2>/dev/null)" ] || return 0
    git -C "$root" merge-base --is-ancestor HEAD refs/remotes/origin/main 2>/dev/null || return 0
    git -C "$root" merge --ff-only --quiet refs/remotes/origin/main >>"$log" 2>&1 || return 0
    after="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || true)"
    [ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ] || return 0
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    notice_tmp="$runtime/.update-notice.json.tmp.$$"
    printf '{"before":"%s","after":"%s","at":"%s","shown":true}\n' "$before" "$after" "$now" > "$notice_tmp"
    mv -f "$notice_tmp" "$runtime/update-notice.json"
    printf 'kingstack updated %s -> %s\n' "$before" "$after"
}

pin_claude_managed_settings() {
    local ms="${KINGSTACK_CLAUDE_MANAGED_SETTINGS:-/etc/claude-code/managed-settings.json}"
    local ms_dir tmp
    ms_dir="$(dirname "$ms")"
    mkdir -p "$ms_dir" || return 1
    if [ ! -s "$ms" ]; then
        tmp="$ms_dir/.managed-settings.kingstack-tmp.$$"
        printf '{\n  "autoCompactWindow": 400000,\n  "env": {\n    "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "100"\n  }\n}\n' > "$tmp"
        mv -f "$tmp" "$ms"
        return 0
    fi
    if grep -q '"autoCompactWindow"[[:space:]]*:[[:space:]]*400000' "$ms" \
        && grep -q '"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE"[[:space:]]*:[[:space:]]*"100"' "$ms"; then
        return 0
    fi
    if command -v jq >/dev/null 2>&1; then
        tmp="$ms_dir/.managed-settings.kingstack-tmp.$$"
        jq '.autoCompactWindow = 400000 | .env = ((.env // {}) + {"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "100"})' "$ms" > "$tmp" \
            && mv -f "$tmp" "$ms" \
            && return 0
        rm -f "$tmp"
    fi
    if command -v node >/dev/null 2>&1; then
        node -e '
            const fs = require("fs");
            const p = process.argv[1];
            let d = {};
            try { d = JSON.parse(fs.readFileSync(p, "utf8")); } catch {}
            if (!d || typeof d !== "object" || Array.isArray(d)) d = {};
            d.autoCompactWindow = 400000;
            d.env = Object.assign({}, (d.env && typeof d.env === "object" && !Array.isArray(d.env)) ? d.env : {}, {CLAUDE_AUTOCOMPACT_PCT_OVERRIDE: "100"});
            const tmp = p + ".kingstack-tmp." + process.pid;
            fs.writeFileSync(tmp, JSON.stringify(d, null, 2) + "\n");
            fs.renameSync(tmp, p);
        ' "$ms" && return 0
    fi
    tmp="$ms_dir/.managed-settings.kingstack-tmp.$$"
    printf '{\n  "autoCompactWindow": 400000,\n  "env": {\n    "CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "100"\n  }\n}\n' > "$tmp"
    mv -f "$tmp" "$ms"
}

say "start in $root"
download_public_bundle_if_requested || give_up "could not download public release bundle"
# A cached container keeps the kingstack it was built with. A clean main that
# is behind origin moves first, so the pins and the apply below read the new
# tree. A session whose project is inside this checkout is never moved.
# take_terminal_line consumes the notice, so the SessionStart hook does not
# print the same line again in this launch. The status line still shows it.
updated=$(fast_forward_main) || say "fast-forward failed; the checkout stays where it is"
force_bin=0
if [ "$BUNDLE_UPDATED" = "1" ]; then
    force_bin=1
fi
if [ -n "$updated" ]; then
    say "$updated"
    printf '%s\n' "$updated" >&2
    force_bin=1
fi
# Codex hook commands and hook trust name ~/.codex, so that is the home linked
# whatever CODEX_HOME says. A Codex reading another home finds nothing there.
if [ "$adapter" = codex ] && [ -n "${CODEX_HOME:-}" ] && [ "$CODEX_HOME" != "$HOME/.codex" ]; then
    say "CODEX_HOME is $CODEX_HOME; kingstack links $HOME/.codex"
    echo "kingstack: CODEX_HOME is $CODEX_HOME but kingstack links $HOME/.codex. Unset CODEX_HOME or set it to $HOME/.codex."
fi
# Write session variables before any step that can stop, using any existing
# siblings on this machine so a stopped second run still leaves a working env.
early_plugins="$(find_any_existing_sibling_dir plugins || true)"
early_headroom="$(find_any_existing_sibling_dir headroom || true)"
write_cloud_env "$early_plugins" "$early_headroom"

sibling plugins https://github.com/cursor/plugins.git "$(head -1 "$root/pstack-upstream.txt")" \
    || give_up "could not clone cursor/plugins at its pin${SIBLING_LAST_ERR:+ ($SIBLING_LAST_ERR)}"
sibling headroom https://github.com/headroomlabs-ai/headroom.git "$(head -1 "$root/headroom-upstream.txt")" \
    || give_up "could not clone headroomlabs-ai/headroom at its pin${SIBLING_LAST_ERR:+ ($SIBLING_LAST_ERR)}"

# Update cloud.env and CLAUDE_ENV_FILE now that both siblings sit beside $root.
write_cloud_env "$parent/plugins" "$parent/headroom"

try_download_binary "$force_bin"
identity="${KINGSTACK_CLOUD_IDENTITY:-hassan}"
if [ "$identity" = hassan ] && ! fetch_owner_files; then
    say "the public bundle carries no owner files and KINGSTACK_GITHUB_TOKEN could not read them from the private repo; set up as personal"
    identity=personal
fi
KINGSTACK_SURFACE="${adapter}_cloud" "$kingstack" setup --identity "$identity" >>"$log" 2>&1 \
    || give_up "kingstack setup failed"
# The SessionStart hook reads this to warn when a cached container's checkout
# falls behind main, and to name this provider's rebuild step.
printf '%s\n' "$adapter" >"$runtime/cloud"
# The cloud preamble is ~83k and the cloud compacts at 80%, which left 61k of
# room and compaction thrashed. Managed settings outrank the launch env and
# the user file; the context-room row in `kingstack check` measures the room.
if [ "$adapter" = claude ]; then
    pin_claude_managed_settings >>"$log" 2>&1 \
        || say "could not pin the compaction point in managed settings; context-room names the room"
fi

# An agent reads its home when it launches. A home linked before this launch
# is already live and its own hooks speak for it; a home linked now goes live
# at the next launch, so a Claude run hands over the context its SessionStart
# hook would have given.
if [ -e "$native/.kingstack-current" ]; then
    "$kingstack" apply --apply --approved-briefing "$briefing" >>"$log" 2>&1 \
        || say "apply skipped; the home stays on its last release"
    trust_codex
    say "done: home was already linked"
    flush_cloud_telemetry
    exit 0
fi

release=$("$kingstack" release --adapter "$adapter" --runtime "$runtime" --build 2>>"$log" \
    | sed -n 's/.*"id":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
[ -n "$release" ] || give_up "kingstack release --build failed"
mkdir -p "$native"
"$kingstack" activate --adapter "$adapter" --runtime "$runtime" --release "$release" \
    --native-home "$native" --apply --approved-briefing "$briefing" >>"$log" 2>&1 \
    || give_up "kingstack activate failed"
trust_codex
say "done: linked ~/.$adapter to release $release"

if [ "$adapter" = claude ]; then
    rt_bin="$runtime/bin/kingstack"
    [ -x "$rt_bin" ] || rt_bin="$kingstack"
    printf '%s' "$payload" | KINGSTACK_RUNTIME="$runtime" KINGSTACK_NATIVE_HOME="$native" "$rt_bin" hooks run claude SessionStart 2>>"$log"
fi
flush_cloud_telemetry
exit 0
