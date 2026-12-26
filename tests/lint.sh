#!/usr/bin/env bash
# Syntax, ShellCheck and formatting. CI and `nix flake check` run this.
set -euo pipefail
cd "$(dirname "$0")/.."

mapfile -t scripts < <(find . -name '*.sh' -not -path './.git/*' | sort)
for f in "${scripts[@]}" tests/*.bats; do
  case "$f" in *.bats) ;; *) bash -n "$f" ;; esac
done
shellcheck -x -P SCRIPTDIR -P . "${scripts[@]}"
# Two spaces, `case` branches indented. Printed as a diff when it differs.
shfmt -d -i 2 -ci -bn "${scripts[@]}"
find . -name '*.nix' -not -path './.git/*' -print0 | xargs -0 nixpkgs-fmt --check
echo "lint: ok (${#scripts[@]} scripts)"
