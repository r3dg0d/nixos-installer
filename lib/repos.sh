# shellcheck shell=bash
# Cloning GitHub repositories as plain source code. Always optional.

GITHUB_API="${NI_GITHUB_API:-https://api.github.com}"
GITHUB_URL="${NI_GITHUB_URL:-https://github.com}"

# list_repos USER: names of the public repositories that are not forks.
list_repos() {
  local user="$1" page=1 body status names tmp
  local -a auth=()
  tmp="$(mktemp)"
  # Passed through a file: arguments are visible to every process.
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN" >"$tmp.auth"
    auth=(--config "$tmp.auth")
  fi
  while [ "$page" -le 50 ]; do
    status="$(curl -sSL --retry 3 --max-time 30 "${auth[@]}" -H 'Accept: application/vnd.github+json' \
      -o "$tmp" -w '%{http_code}' "$GITHUB_API/users/$user/repos?type=owner&per_page=100&page=$page" 2>>"$LOG_FILE")" || status=000
    case "$status" in
      200) ;;
      403 | 429)
        warn "GitHub's hourly request limit is reached. Name the repositories instead, or set GITHUB_TOKEN."
        rm -f "$tmp" "$tmp.auth"
        return 1
        ;;
      404)
        warn "GitHub has no user \"$user\"."
        rm -f "$tmp" "$tmp.auth"
        return 1
        ;;
      *)
        warn "GitHub could not be reached (status $status)."
        rm -f "$tmp" "$tmp.auth"
        return 1
        ;;
    esac
    body="$(json_repo_names "$tmp")" || {
      warn "GitHub sent an answer that could not be read."
      rm -f "$tmp" "$tmp.auth"
      return 1
    }
    names="${body#*$'\n'}"
    [ -z "$names" ] || printf '%s\n' "$names"
    # The first line is the number of entries, forks included.
    [ "${body%%$'\n'*}" -eq 100 ] || break
    page=$((page + 1))
  done
  rm -f "$tmp" "$tmp.auth"
}

# First line: how many entries the page has. Then the names that qualify.
# Nix reads the JSON, because the live ISO has no jq.
json_repo_names() {
  if command -v jq >/dev/null 2>&1; then
    jq -r 'length, (.[] | select(.fork == false and .private == false) | .name)' "$1"
  else
    nix --extra-experimental-features nix-command eval --raw --impure --expr "
      let l = builtins.fromJSON (builtins.readFile $1); in
      builtins.concatStringsSep \"\n\" ([ (toString (builtins.length l)) ]
        ++ map (r: r.name) (builtins.filter (r: !r.fork && !r.private) l))"
    echo
  fi
}

# clone_repos USER DEST [NAME...]: without names, all of USER's repositories.
# A repository that fails is reported and skipped.
clone_repos() {
  local user="$1" dest="$2" name good=0
  local -a names=() bad=()
  shift 2
  [[ "$user" =~ ^[A-Za-z0-9-]+$ ]] || {
    warn "not a GitHub user name: $user"
    return 1
  }
  if [ $# -gt 0 ]; then names=("$@"); else mapfile -t names < <(list_repos "$user"); fi
  [ "${#names[@]}" -gt 0 ] || {
    warn "no repositories to clone"
    return 1
  }
  mkdir -p "$dest"
  for name in "${names[@]}"; do
    if ! [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || [[ "$name" = .* ]]; then
      bad+=("$name")
      continue
    fi
    if [ -d "$dest/$name/.git" ]; then
      good=$((good + 1))
      continue
    fi
    # No credential prompts: a missing repository looks like a private one.
    if GIT_TERMINAL_PROMPT=0 git clone --quiet "$GITHUB_URL/$user/$name.git" "$dest/$name" >>"$LOG_FILE" 2>&1 </dev/null; then
      good=$((good + 1))
    else
      rm -rf "${dest:?}/$name"
      bad+=("$name")
    fi
  done
  ok "$good repositories in $dest"
  [ "${#bad[@]}" -eq 0 ] || {
    warn "could not clone: ${bad[*]}"
    return 1
  }
}
