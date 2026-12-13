#!/usr/bin/env bash
# preflight.sh - run what CI runs, locally, before a push (Emkraan github-repo-standard 8c).
# preflight-template: v2 (canonical: Emkraan/apollo scripts/preflight-template.sh; edit only the per-repo block)
#
#   scripts/preflight.sh                      lint and test what this branch changed against origin/main
#   scripts/preflight.sh --all                everything regardless of the diff
#   scripts/preflight.sh --body-file FILE     also lint the PR body issue declaration
#   scripts/preflight.sh --pre-push           hook mode (quiet when nothing relevant changed)
#
# Runs EXACTLY the shared base gate's ruff step (`ruff check` then `ruff format --check`, with the caller's ruff-exclude) at
# the version CI uses, then the repo's CI test steps (run_unittests, run_step in extra_checks). The ruff pin is the caller's
# `ruff-version:` input, else a literal `ruff==X.Y.Z` in the CI file, else the default of the pinned gate workflow it calls, so
# it cannot drift from CI. Ruff comes from `uvx ruff@<pin>`; a PATH ruff is used only at that exact version. Ruff runs only
# when a .py file or ruff config changed. No browser is ever started. Exit 0 = pass, non-zero = fail.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 2

# ---- per-repo configuration -------------------------------------------------------------
CI_FILE=".github/workflows/validate.yml" # the workflow whose `base` job calls the shared PR gate (or that carries ruff==X.Y.Z)
RUFF_DIRS=(.)                            # directories CI runs ruff in (relative to repo root)
ALLOW_CLOSING=0                          # 1 = Closes/Fixes #N is a valid PR-body form here
PY_DEPS=()                               # what CI installs for its Python tests (the pinned ruff is added)
shard_plan() { :; }                      # optional: print a work list of test modules for a directory ($1), one per line
extra_checks() {                         # repo-specific CI steps: run_unittests <label> <dir> <changed-pattern>, run_step <label> <cmd...>
  :
  # A CI test step that stays in CI (needs a browser, a service, a secret or a heavy runtime) is named, one line each:
  #   # preflight: tests stay in CI: <the CI command>: <browser|service|secret|heavy-runtime>
}
# ---- end per-repo configuration ---------------------------------------------------------

MODE=manual
ALL=0
BODY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --pre-push) MODE=hook ;;
    --all) ALL=1 ;;
    --body-file) BODY="${2:-}"; shift ;;
    -h | --help) sed -n 2,14p "$0"; exit 0 ;;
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
  local t0=$SECONDS
  if "$@"; then echo "preflight: ok    $label ($((SECONDS - t0))s)"; else echo "preflight: FAIL  $label ($((SECONDS - t0))s)"; FAILS+=("$label"); fi
}

repo_id() { # stable per repository: every worktree of it shares one cache (a worktree name is not an id)
  local c
  c=$(git rev-parse --git-common-dir 2>/dev/null) && c=$(cd "$c" 2>/dev/null && pwd) || { basename "$PWD"; return; }
  basename "$(dirname "$c")"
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

# ---- pass cache --------------------------------------------------------------------------
# The same tree that already passed this script (same merge base, same script, same CI file that
# pins ruff and lists the tests) cannot pass differently, so a re-push after an amend, a rebase onto
# an unchanged base or a failed network push is free. Not used when a PR body is linted: the body is
# not part of the tree. PREFLIGHT_NO_CACHE=1 disables it; entries older than 14 days are dropped.
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/preflight-pass/$(repo_id)"
CACHE_KEY=""
if [ -z "$BODY" ] && [ -z "${PREFLIGHT_NO_CACHE:-}" ]; then
  CACHE_KEY=$(printf '%s|%s|%s|%s|%s' "$(git rev-parse 'HEAD^{tree}' 2>/dev/null)" "$base" "$ALL" \
    "$(cat "${BASH_SOURCE[0]}" "$CI_FILE" 2>/dev/null | shasum | cut -c1-16)" "$(git diff HEAD --stat 2>/dev/null | shasum | cut -c1-8)" | shasum | cut -c1-24)
  if [ -n "$CACHE_KEY" ] && [ -e "$CACHE_DIR/$CACHE_KEY" ]; then
    echo "preflight: ok    cached (this exact tree already passed)"
    echo "preflight: PASS"
    exit 0
  fi
fi

# ---- ruff -------------------------------------------------------------------------------
ruff_pin() {
  local pins sha cache url body
  pins=$(sed -n 's/^ *ruff-version: *"\{0,1\}\([0-9][0-9.]*\)"\{0,1\} *$/\1/p' "$CI_FILE" 2>/dev/null | sort -u)
  [ -n "$pins" ] || pins=$(grep -ohE 'ruff==[0-9]+\.[0-9]+\.[0-9]+' "$CI_FILE" 2>/dev/null | sed 's/^ruff==//' | sort -u)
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

ruff_exclude_args() { # the gate's `ruff-exclude:` input, space separated, as --extend-exclude flags
  local p
  for p in $(sed -n 's/^ *ruff-exclude: *["'\'']\{0,1\}\(.*[^"'\'' ]\)["'\'']\{0,1\} *$/\1/p' "$CI_FILE" 2>/dev/null | head -1); do
    printf '%s\n' "--extend-exclude" "$p"
  done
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

ruff_dir() { # ruff_dir <dir> <prefix>
  local dir=$1 prefix=$2
  (
    cd "$dir" || exit 2
    excl=()
    while IFS= read -r a; do [ -n "$a" ] && excl+=("$a"); done < <(cd "$OLDPWD" && ruff_exclude_args)
    $prefix check ${excl[@]+"${excl[@]}"} . && $prefix format --check ${excl[@]+"${excl[@]}"} .
  )
}

ruff_pattern() { # the changed-file pattern for one ruff directory
  if [ "$1" = . ]; then printf '%s' '\.py$|(^|/)(pyproject|ruff|\.ruff)\.toml$'; else printf '%s' "^${1}/.*(\.py|pyproject\.toml|ruff\.toml)\$"; fi
}

run_ruff() {
  local pin prefix dir pattern need=0
  for dir in "${RUFF_DIRS[@]}"; do # nothing to lint in this diff (or no Python at all): do not even resolve the pin
    if [ "$ALL" -eq 1 ]; then
      git ls-files -- "$dir" | grep -q '\.py$' && need=1
    else
      changed_match "$(ruff_pattern "$dir")" && need=1
    fi
  done
  [ "$need" -eq 1 ] || return 0
  pin=$(ruff_pin) || { echo "preflight: FAIL  ruff pin: $CI_FILE must carry one ruff-version: X.Y.Z or ruff==X.Y.Z, or call the pinned gate workflow"; FAILS+=("ruff pin"); RAN=1; return; }
  prefix=$(ruff_cmd "$pin") || {
    echo "preflight: FAIL  ruff $pin unavailable: install uv (https://docs.astral.sh/uv/) so uvx can fetch it"
    FAILS+=("ruff unavailable"); RAN=1; return
  }
  for dir in "${RUFF_DIRS[@]}"; do
    pattern=$(ruff_pattern "$dir")
    if [ "$ALL" -eq 1 ] || changed_match "$pattern"; then
      run_step "ruff $pin check + format --check ($dir)" ruff_dir "$dir" "$prefix"
    fi
  done
}

# ---- CI unit tests in a pinned venv ------------------------------------------------------
# CI runs `python3 -m unittest discover` with PyYAML, jsonschema, jinja2 and the pinned ruff
# installed; a bare local python lacks them, so a test that only fails with them (a variable
# name that must end in _armed, a registry check) passed locally and failed in CI. Here the same
# dependencies live in a cached venv (rebuilt when the dependency list or ruff pin changes), and
# git runs with no global config so a machine-wide hooksPath or identity gate cannot fail a test
# that makes its own throwaway commits.
venv_ok() { [ -x "$1/bin/python" ] && [ "$(cat "$1/.deps" 2>/dev/null)" = "$2" ]; }

venv_python() {
  local pin dir key lock waited=0
  pin=$(ruff_pin) || return 1
  dir="${XDG_CACHE_HOME:-$HOME/.cache}/preflight-venv/$(repo_id)"
  key=$(printf '%s' "${PY_DEPS[*]:-} ruff==$pin" | shasum | cut -c1-12)
  if ! venv_ok "$dir" "$key"; then
    command -v uv >/dev/null 2>&1 || { echo "preflight: uv is required for the test venv" >&2; return 1; }
    mkdir -p "$(dirname "$dir")"
    lock="$dir.lock"
    # One builder at a time across all worktrees; a waiter reuses what the builder produced.
    while ! mkdir "$lock" 2>/dev/null; do
      venv_ok "$dir" "$key" && break
      waited=$((waited + 1))
      [ "$waited" -gt 360 ] && rm -rf "$lock" # a lock older than three minutes is stale
      sleep 0.5
    done
    if ! venv_ok "$dir" "$key"; then
      rm -rf "$dir" && uv venv --quiet "$dir" \
        && uv pip install --quiet --python "$dir/bin/python" ${PY_DEPS[@]+"${PY_DEPS[@]}"} "ruff==$pin" \
        && echo "$key" >"$dir/.deps" || { rmdir "$lock" 2>/dev/null; return 1; }
    fi
    rmdir "$lock" 2>/dev/null
  fi
  printf '%s\n' "$dir"
}

repo_state() { # core.bare, HEAD and the staged index: what a test must never move
  printf '%s|%s|%s' "$(git config --get core.bare 2>/dev/null)" "$(git rev-parse HEAD 2>/dev/null)" \
    "$(git diff-index --cached HEAD 2>/dev/null | cksum)"
}

unittest_dir() { # unittest_dir <venv> <dir>
  local venv=$1 dir=$2 log rc before after
  log=$(mktemp)
  before=$(repo_state)
  # A pre-push hook runs with GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE and friends exported. Tests that
  # build scratch repos (git init, git commit) would then act on THIS repository: they committed junk
  # onto the branch being pushed and flipped core.bare in the shared config. Run them with no GIT_* at all.
  # Suites with many modules run as parallel shards (xargs -P, about three shards per worker) of the same
  # modules discover would load; PREFLIGHT_JOBS=1 forces CI's single discover run. This is safe because the
  # suite is hermetic: scripts/test-isolation-check.sh <dir> runs every module alone and reports any that
  # only pass after another module ran (none left on 2026-11-23). If that ever regresses, a failing shard is
  # re-run as one discover run before anything is reported, so shards cannot block a push, and a WARNING
  # names the test that depends on import order. Output is only printed for a failure.
  local jobs=${PREFLIGHT_JOBS:-0} mods nmods chunk par=0 slow shardlog="" plan
  if ! [ "$jobs" -gt 0 ] 2>/dev/null; then # an explicit PREFLIGHT_JOBS is used as given; the detected CPU count is capped
    jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
    [ "$jobs" -gt 8 ] && jobs=8
  fi
  mods=$(cd "$dir" && ls test_*.py 2>/dev/null | sed 's/\.py$//')
  nmods=$(printf '%s\n' "$mods" | grep -c .)
  if [ "$jobs" -gt 1 ] && [ "$nmods" -ge 16 ]; then
    chunk=$(( (nmods + jobs * 3 - 1) / (jobs * 3) ))
    # A repo may print its own weighted work list (heaviest module first, one per line) from shard_plan; xargs then hands the
    # next line to whichever worker frees up. Everything else keeps the fixed chunking.
    plan=$(shard_plan "$dir" 2>/dev/null) || plan=""
    if [ -n "$plan" ] && [ "$(printf '%s\n' "$plan" | tr ' ' '\n' | grep -c .)" -eq "$nmods" ]; then mods=$plan; chunk=0; fi
    printf '%s\n' "$mods" | env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_PREFIX -u GIT_COMMON_DIR \
      -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_EXEC_PATH \
      PATH="$venv/bin:$PATH" PYTHONPATH="$dir${PYTHONPATH:+:$PYTHONPATH}" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      xargs $([ "$chunk" -eq 0 ] && echo -L1 || echo "-n $chunk") -P "$jobs" "$venv/bin/python" -m unittest >"$log" 2>&1
    rc=$?
    par=1
  else
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_PREFIX -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY \
      -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_EXEC_PATH \
      PATH="$venv/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      "$venv/bin/python" -m unittest discover -s "$dir" >"$log" 2>&1
    rc=$?
  fi
  if [ "$par" -eq 1 ] && [ $rc -ne 0 ]; then
    # A shard failed. Test modules that depend on import order (a shared stub another module creates)
    # can fail only when shards split them apart, which CI never does. Confirm with the single discover
    # run CI uses before reporting: only that result can block a push.
    slow=$(grep -E '^(ERROR|FAIL):|Error:' "$log" | sed 's/^[A-Z]*: //' | head -5)
    shardlog=$(mktemp); cp "$log" "$shardlog"
    echo "preflight: note  a parallel shard failed (exit $rc); re-running as one discover run (CI's shape) to confirm" >&2
    # Say what failed in the shard: an empty list means a shard died without a test failure (killed, out
    # of memory, an import crash), which the re-run hides. Keep the evidence in the output.
    grep -v '^{' "$log" | grep -E '^(ERROR|FAIL)|^FAILED|Error:|Killed|Traceback' | head -12 >&2
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_PREFIX -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY \
      -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_EXEC_PATH \
      PATH="$venv/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      "$venv/bin/python" -m unittest discover -s "$dir" >"$log" 2>&1
    rc=$?
    if [ $rc -eq 0 ]; then
      # Fail loudly (2026-11-28): the fallback hid an import-order dependency, and its extra single run made
      # every push 100+ s, longer than GitHub keeps the HTTPS connection git opens before the hook, so pushes
      # died with "unexpected disconnect while reading sideband packet". Name the module and stop here.
      echo "preflight: FAIL  passed as one run but failed in shards: a test module depends on import order" >&2
      echo "preflight:       modules in the shard failure: $(grep -oE 'tests/test_[A-Za-z0-9_]+\.py' "$shardlog" | sort -u | tr '\n' ' ')" >&2
      echo "preflight:       first lines: $(printf '%s' "$slow" | tr '\n' ' ')" >&2
      echo "preflight:       fix the module so it imports on its own; PREFLIGHT_ALLOW_ORDER_DEPENDENCE=1 skips this failure" >&2
      [ "${PREFLIGHT_ALLOW_ORDER_DEPENDENCE:-0}" = 1 ] || rc=1
    fi
  fi
  [ $rc -eq 0 ] || { grep -v '^{' "$log" | grep -E '^(ERROR|FAIL)|^Ran|^FAILED|Error:' | head -40; }
  rm -f "$log" ${shardlog:+"$shardlog"}
  after=$(repo_state)
  if [ "$before" != "$after" ]; then
    # A test acted on this repository (core.bare, HEAD or the index moved). Put the bare flag back
    # and fail: the junk it wrote must not be pushed (a test builds its scratch repository in a temp dir with its own environment).
    prev=${before%%|*}
    if [ -n "$prev" ]; then git config core.bare "$prev"; else git config --unset core.bare 2>/dev/null; fi
    echo "preflight: a test changed the repository it runs in (core.bare|HEAD|index $before -> $after); core.bare restored" >&2
    return 1
  fi
  return $rc
}

run_unittests() { # run_unittests <label> <dir> <changed-pattern>
  local label=$1 dir=$2 pattern=$3 venv
  [ -d "$dir" ] || return 0
  if [ "$ALL" -eq 1 ] || changed_match "$pattern"; then
    venv=$(venv_python) || { echo "preflight: FAIL  test venv unavailable ($label)"; FAILS+=("test venv"); RAN=1; return; }
    run_step "$label" unittest_dir "$venv" "$dir"
  fi
}

run_ruff
extra_checks

# ---- PR body issue declaration -----------------------------------------------------------
if [ -n "$BODY" ]; then
  lint="${APOLLO_DIR:-$HOME/GitHub/apollo}/scripts/pr-body-lint.py"
  if [ ! -f "$BODY" ]; then
    echo "preflight: FAIL  PR body file not found: $BODY"; FAILS+=("pr body"); RAN=1
  elif [ -f "$lint" ]; then
    args=("$lint" "$BODY"); [ "$ALLOW_CLOSING" -eq 1 ] && args+=(--allow-closing)
    run_step "PR body issue declaration" python3 -I "${args[@]}"
  else
    echo "preflight: WARNING  $lint not found (set APOLLO_DIR); PR body NOT linted. Clone Emkraan/apollo to ~/GitHub/apollo." >&2
    RAN=1
  fi
elif [ "$MODE" = manual ]; then
  echo "preflight: note  no --body-file given; lint the PR body with: scripts/preflight.sh --body-file <file>"
fi

if [ "${#FAILS[@]}" -gt 0 ]; then
  echo "preflight: FAIL (${FAILS[*]}). Fix, then push again."
  exit 1
fi
[ "$RAN" -eq 1 ] || { [ "$MODE" = hook ] || echo "preflight: nothing to check in this diff"; }
if [ "$RAN" -eq 1 ]; then
  echo "preflight: PASS"
  if [ -n "$CACHE_KEY" ]; then
    mkdir -p "$CACHE_DIR" && : >"$CACHE_DIR/$CACHE_KEY"
    find "$CACHE_DIR" -type f -mtime +14 -delete 2>/dev/null
  fi
fi
exit 0
