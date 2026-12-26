# shellcheck shell=bash
# shellcheck disable=SC2034 # used by the scripts that source this
# Output, logging, prompts and command wrappers shared by the scripts.

# ---------- logging ----------
# Values listed in SECRETS are replaced before anything reaches the log.
SECRETS=()
LOG_FILE="${LOG_FILE:-/dev/null}"

redact() { # redact TEXT
  local text="$1" s
  for s in "${SECRETS[@]}"; do
    [ -n "$s" ] && text="${text//"$s"/[redacted]}"
  done
  printf '%s' "$text"
}
log() { redact "$(date +%H:%M:%S) $*"$'\n' >>"$LOG_FILE"; }

# ---------- output ----------
setup_colors() {
  if [ -t 2 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
    C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_BLUE=$'\e[36m' C_BOLD=$'\e[1m' C_DIM=$'\e[2m' C_OFF=$'\e[0m'
  else
    C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_BOLD='' C_DIM='' C_OFF=''
  fi
}
setup_colors

say() { printf '%s\n' "$*" >&2; }
info() {
  say "  $*"
  log "$*"
}
ok() {
  say "  ${C_GREEN}ok${C_OFF}  $*"
  log "ok: $*"
}
warn() {
  say "  ${C_YELLOW}warning${C_OFF}  $*"
  log "WARNING: $*"
}
section() {
  say ""
  say "${C_BOLD}${C_BLUE}── $* ──${C_OFF}"
  log "== $*"
}
die() { # die MESSAGE [WHAT TO DO]
  say ""
  say "  ${C_RED}${C_BOLD}error${C_OFF}  $1"
  [ $# -lt 2 ] || say "         $2"
  log "ERROR: $1"
  DIED=yes
  exit 1
}

# ---------- running commands ----------
DRY_RUN="${DRY_RUN:-no}"
DEBUG="${DEBUG:-no}"

would() {
  say "  ${C_DIM}would run${C_OFF}  $*"
  log "dry-run: $*"
}

# run WHAT CMD...: a step that has to work. Its output goes to the log.
run() {
  local what="$1" rc=0
  shift
  if [ "$DRY_RUN" = yes ]; then
    would "$*"
    return 0
  fi
  log "+ $*"
  [ "$DEBUG" = no ] || say "  ${C_DIM}+ $(redact "$*")${C_OFF}"
  "$@" >>"$LOG_FILE" 2>&1 </dev/null || rc=$?
  [ "$rc" -eq 0 ] || fail_with_log "$what failed (exit status $rc)"
}

fail_with_log() {
  if [ -s "$LOG_FILE" ]; then
    say ""
    say "  From the log:"
    first_error "$LOG_FILE" | cut -c1-200 | sed 's/^/    /' >&2
  fi
  die "$1" "Full log: $LOG_FILE"
}

# first_error FILE: what went wrong. Nix reports the cause first and then
# everything that needed it, so the last lines rarely say. From the last command.
first_error() {
  awk '
    /^([0-9:]+ )?\+ / { n = 0; found = 0 }
    { all[++m] = $0 }
    /^ *error:/ { found++ }
    found == 1 && n < 200 { block[++n] = $0 }
    END {
      if (!n) { for (i = (m > 12 ? m - 11 : 1); i <= m; i++) print all[i]; exit }
      print block[1]
      for (i = (n > 12 ? n - 10 : 2); i <= n; i++) print block[i]
    }' "$1"
}

# Reads a log: did a download fail, rather than a build?
download_failed() {
  grep -qiE 'unable to download|cannot download|HTTP error|curl: \([0-9]+\)|could not resolve host|connection (timed out|reset|refused)|timeout was reached|temporary failure in name resolution'
}

# ---------- prompts ----------
# Read from the terminal, so prompts work when the script comes in on stdin.
TTY="${NI_TTY:-/dev/tty}"
ASSUME_DEFAULTS="${ASSUME_DEFAULTS:-no}"
have_tty() { { : <"$TTY"; } 2>/dev/null; }

open_tty() {
  [ -z "${TTY_FD:-}" ] || return 0
  have_tty || die "a question needs an answer but there is no terminal: $1" \
    "Pass the answer as an option; see --help."
  exec {TTY_FD}<"$TTY"
}

read_line() { # read_line VAR PROMPT
  open_tty "$2"
  printf '  %s%s%s ' "$C_BOLD" "$2" "$C_OFF" >&2
  IFS= read -r "$1" <&"$TTY_FD" || die "no more input while asking: $2"
}

# ask VAR PROMPT DEFAULT [VALIDATOR]
# Keeps a value that is already set (from an option), after validating it.
# A validator prints what is wrong and returns 1.
ask() {
  local __var="$1" __prompt="$2" __default="${3:-}" __check="${4:-}" __ans __why
  if [ -n "${!__var:-}" ] || { [ "$ASSUME_DEFAULTS" = yes ] && [ -n "$__default" ]; }; then
    [ -n "${!__var:-}" ] || printf -v "$__var" '%s' "$__default"
    if [ -n "$__check" ]; then
      __why="$("$__check" "${!__var}")" || die "$__why"
    fi
    return 0
  fi
  while :; do
    read_line __ans "$__prompt${__default:+ [$__default]}:"
    __ans="${__ans:-$__default}"
    [ -n "$__ans" ] || {
      say "    Please type an answer."
      continue
    }
    if [ -n "$__check" ] && ! __why="$("$__check" "$__ans")"; then
      say "    $__why"
      continue
    fi
    printf -v "$__var" '%s' "$__ans"
    return 0
  done
}

# choose VAR PROMPT DEFAULT "value|description"...: numbered choices.
choose() {
  local __var="$1" __prompt="$2" __default="$3" __ans __i __n=0 __d=''
  local -a __opts=("${@:4}")
  if [ -z "${!__var:-}" ] && [ "$ASSUME_DEFAULTS" = yes ]; then printf -v "$__var" '%s' "$__default"; fi
  if [ -n "${!__var:-}" ]; then
    for __i in "${__opts[@]}"; do [ "${__i%%|*}" != "${!__var}" ] || return 0; done
    die "$__prompt: \"${!__var}\" is not one of: $(printf '%s ' "${__opts[@]%%|*}")"
  fi
  say "  $__prompt"
  for __i in "${__opts[@]}"; do
    __n=$((__n + 1))
    [ "${__i%%|*}" != "$__default" ] || __d="$__n"
    printf '    %s%d%s  %-12s %s\n' "$C_BOLD" "$__n" "$C_OFF" "${__i%%|*}" "${__i#*|}" >&2
  done
  while :; do
    read_line __ans "Choice [$__d]:"
    __ans="${__ans:-$__d}"
    if [[ "$__ans" =~ ^[0-9]{1,2}$ ]] && ((10#$__ans >= 1 && 10#$__ans <= __n)); then
      __ans="${__opts[10#$__ans - 1]}"
      printf -v "$__var" '%s' "${__ans%%|*}"
      return 0
    fi
    for __i in "${__opts[@]}"; do
      if [ "${__i%%|*}" = "$__ans" ]; then
        printf -v "$__var" '%s' "$__ans"
        return 0
      fi
    done
    say "    Type a number from 1 to $__n."
  done
}

ask_yes_no() { # ask_yes_no VAR PROMPT DEFAULT(yes|no)
  local __var="$1" __ans
  if [ -z "${!__var:-}" ] && [ "$ASSUME_DEFAULTS" = yes ]; then printf -v "$__var" '%s' "$3"; fi
  if [ -n "${!__var:-}" ]; then
    __ans="$(yes_no "${!__var}")" || die "$2 expects yes or no, not \"${!__var}\""
    printf -v "$__var" '%s' "$__ans"
    return 0
  fi
  while :; do
    read_line __ans "$2 (yes/no) [$3]:"
    if __ans="$(yes_no "${__ans:-$3}")"; then
      printf -v "$__var" '%s' "$__ans"
      return 0
    fi
    say "    Type yes or no."
  done
}
yes_no() {
  case "${1,,}" in
    y | yes | true | 1 | on) echo yes ;;
    n | no | false | 0 | off) echo no ;;
    *) return 1 ;;
  esac
}

# ask_secret VAR PROMPT MINIMUM_LENGTH: hidden, typed twice.
ask_secret() {
  local __var="$1" __prompt="$2" __min="$3" __a='' __b=''
  if [ -n "${!__var:-}" ]; then
    SECRETS+=("${!__var}")
    return 0
  fi
  open_tty "$__prompt"
  while :; do
    printf '  %s%s%s (hidden): ' "$C_BOLD" "$__prompt" "$C_OFF" >&2
    IFS= read -rs __a <&"$TTY_FD" || die "no more input while asking for the $__prompt"
    printf '\n  %sOnce more%s: ' "$C_BOLD" "$C_OFF" >&2
    IFS= read -rs __b <&"$TTY_FD" || die "no more input while asking for the $__prompt"
    printf '\n' >&2
    if [ "${#__a}" -lt "$__min" ]; then
      say "    Use at least $__min character(s)."
      continue
    fi
    if [ "$__a" != "$__b" ]; then
      say "    The two did not match. Try again."
      continue
    fi
    break
  done
  printf -v "$__var" '%s' "$__a"
  SECRETS+=("$__a")
}

read_secret_file() { # read_secret_file VAR FILE: first line of FILE
  local __line=''
  [ -r "$2" ] || die "cannot read $2"
  IFS= read -r __line <"$2" || [ -n "$__line" ] || die "$2 is empty"
  printf -v "$1" '%s' "$__line"
}

# any_file GLOB: whether an unquoted pattern matched anything.
any_file() { [ -e "$1" ]; }

in_list() { # in_list WORD ITEM...
  local w="$1" i
  shift
  for i in "$@"; do [ "$i" != "$w" ] || return 0; done
  return 1
}

# Quote a value as a Nix string.
nix_str() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//\$/\\\$}"
  s="${s//$'\n'/\\n}"
  printf '"%s"' "$s"
}
