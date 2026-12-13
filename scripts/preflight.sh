#!/usr/bin/env bash
# preflight.sh - run what CI runs, locally, before a push (Emkraan github-repo-standard 8c).
# preflight-template: v1 (canonical: Emkraan/apollo scripts/preflight-template.sh; edit only the per-repo block)
#
#   scripts/preflight.sh                      lint what this branch changed against origin/main
#   scripts/preflight.sh --all                lint everything regardless of the diff
#   scripts/preflight.sh --body-file FILE     also lint the PR body issue declaration
#   scripts/preflight.sh --pre-push           hook mode (quiet when nothing relevant changed)
#
# Runs EXACTLY the shared base gate's ruff step (`ruff check` then `ruff format --check`, with the caller's ruff-exclude)
# at the version CI uses: the caller's `ruff-version:` input, else the default of the pinned gate workflow it calls, so it
# cannot drift from CI. Ruff comes from `uvx ruff@<pin>`; a PATH ruff is used only at that exact version. Ruff runs only when
# a .py file or ruff config changed. No browser is ever started. Exit 0 = pass, non-zero = fail.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 2

# ---- per-repo configuration -------------------------------------------------------------
CI_FILE=".github/workflows/validate.yml"
extra_checks() { :; }                    # repo-specific CI steps: run_step "label" cmd...
# A CI test step that stays in CI (needs a browser, a service, a secret or a heavy runtime) is named here, one line each:
#   # preflight: tests stay in CI: <step>: <browser|service|secret|heavy-runtime>
# ---- end per-repo configuration ---------------------------------------------------------

MODE=manual
ALL=0
BODY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --pre-push) MODE=hook ;;
    --all) ALL=1 ;;
    --body-file) BODY="${2:-}"; shift ;;
    -h | --help) sed -n 3,9p "$0"; exit 0 ;;
    *) echo "preflight: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

FAILS=()
RAN=0
run_step() { # run_step <label> <command...>
  local label=$1
  shift
  RAN=1
  if "$@"; then echo "preflight: ok    $label"; else echo "preflight: FAIL  $label"; FAILS+=("$label"); fi
}

# Files this branch changes: committed (vs the merge base with origin/main) plus tracked edits.
base=""
for ref in origin/main origin/master main; do
  git rev-parse -q --verify "$ref" >/dev/null && base=$(git merge-base HEAD "$ref" 2>/dev/null) && break
done
changed_files() {
  if [ "$ALL" -eq 1 ] || [ -z "$base" ]; then git ls-files; return; fi
  { git diff --name-only "$base" HEAD; git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u
}
CHANGED=$(changed_files)
changed_match() { printf '%s\n' "$CHANGED" | grep -Eq "$1"; }

# ---- ruff -------------------------------------------------------------------------------
# The pin: the caller's own `ruff-version:`, else the default of the gate workflow it pins by sha.
ruff_pin() {
  local pins sha cache url body
  pins=$(sed -n 's/^ *ruff-version: *"\{0,1\}\([0-9][0-9.]*\)"\{0,1\} *$/\1/p' "$CI_FILE" 2>/dev/null | sort -u)
  if [ -n "$pins" ]; then
    [ "$(printf '%s\n' "$pins" | wc -l)" -eq 1 ] || return 1
    printf '%s\n' "$pins"; return 0
  fi
  sha=$(sed -n 's#.*uses: *Emkraan/\.github/\.github/workflows/reusable-pr-check\.yml@\([0-9a-f]\{40\}\).*#\1#p' "$CI_FILE" 2>/dev/null | sort -u)
  [ -n "$sha" ] && [ "$(printf '%s\n' "$sha" | wc -l)" -eq 1 ] || return 1
  cache="${XDG_CACHE_HOME:-$HOME/.cache}/preflight-ruff-pin/$sha"
  if [ ! -s "$cache" ]; then
    mkdir -p "$(dirname "$cache")"
    url="https://raw.githubusercontent.com/Emkraan/.github/$sha/.github/workflows/reusable-pr-check.yml"
    body=$(curl -fsSL --connect-timeout 10 --max-time 30 "$url" 2>/dev/null) || return 1
    printf '%s\n' "$body" | awk '/^ *ruff-version:/ {f=1} f && /default:/ {gsub(/[" ]/, "", $2); print $2; exit}' > "$cache.tmp"
    [ -s "$cache.tmp" ] && mv "$cache.tmp" "$cache" || { rm -f "$cache.tmp"; return 1; }
  fi
  cat "$cache"
}

ruff_cmd() { # prints the command prefix for the pinned ruff
  local pin=$1
  if command -v uvx >/dev/null 2>&1; then
    echo "uvx --quiet ruff@$pin"
  elif command -v ruff >/dev/null 2>&1 && [ "$(ruff --version | awk '{print $2}')" = "$pin" ]; then
    echo "ruff"
  else
    return 1
  fi
}

ruff_exclude_args() { # the gate's `ruff-exclude:` input, space separated, as --extend-exclude flags
  local p
  for p in $(sed -n 's/^ *ruff-exclude: *["'\'']\{0,1\}\(.*[^"'\'' ]\)["'\'']\{0,1\} *$/\1/p' "$CI_FILE" 2>/dev/null | head -1); do
    printf '%s\n' "--extend-exclude" "$p"
  done
}

ruff_run() { # ruff_run <prefix>
  local prefix=$1 excl=()
  while IFS= read -r a; do [ -n "$a" ] && excl+=("$a"); done < <(ruff_exclude_args)
  $prefix check ${excl[@]+"${excl[@]}"} . && $prefix format --check ${excl[@]+"${excl[@]}"} .
}

run_ruff() {
  local pin prefix
  if [ "$ALL" -ne 1 ] && ! changed_match '\.py$|(^|/)(pyproject|ruff|\.ruff)\.toml$'; then return; fi
  pin=$(ruff_pin) || { echo "preflight: FAIL  ruff pin: $CI_FILE must carry one ruff-version: X.Y.Z or call the pinned gate workflow"; FAILS+=("ruff pin"); RAN=1; return; }
  prefix=$(ruff_cmd "$pin") || {
    echo "preflight: FAIL  ruff $pin unavailable: install uv (https://docs.astral.sh/uv/) so uvx can fetch it"
    FAILS+=("ruff unavailable"); RAN=1; return
  }
  run_step "ruff $pin check + format --check" ruff_run "$prefix"
}

# ---- PR body ----------------------------------------------------------------------------
run_body() {
  local lint="${APOLLO_DIR:-$HOME/GitHub/apollo}/scripts/pr-body-lint.py"
  [ -n "$BODY" ] || return 0
  if [ -f "$lint" ]; then run_step "PR body declaration" python3 "$lint" "$BODY"
  else echo "preflight: WARN  PR body lint skipped: $lint not found (clone Emkraan/apollo or set APOLLO_DIR)"; fi
}

run_ruff
run_body
extra_checks

if [ "${#FAILS[@]}" -gt 0 ]; then
  echo "preflight: FAIL (${FAILS[*]})"
  exit 1
fi
if [ "$RAN" -eq 0 ] && [ "$MODE" = hook ]; then exit 0; fi
[ "$RAN" -eq 0 ] && echo "preflight: ok    nothing to run for this diff"
echo "preflight: PASS"
