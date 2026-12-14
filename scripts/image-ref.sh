#!/usr/bin/env bash
# Sourceable helper (no side effects on load; bash-3 safe): parse an instance `image` file.
#   read_image_ref <file>
# Prints the validated image reference on stdout (exit 0). On failure prints only the reason on stderr and
# returns 1. Rules: CRLF tolerated; blank lines and # comment lines ignored; exactly one value remains;
# surrounding whitespace trimmed; value must match ^[A-Za-z0-9][A-Za-z0-9._/:@-]*$.
read_image_ref() {
  local f="$1" line v="" count=0
  [ -r "$f" ] || { echo "cannot read file" >&2; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    case "$line" in ''|'#'*) continue ;; esac
    count=$((count+1)); v="$line"
  done <"$f"
  [ "$count" -gt 0 ] || { echo "no image reference (file is empty or only comments)" >&2; return 1; }
  [ "$count" -eq 1 ] || { echo "expected exactly one image reference, found $count" >&2; return 1; }
  [[ "$v" =~ ^[A-Za-z0-9][A-Za-z0-9._/:@-]*$ ]] || { echo "invalid image reference '$v' (allowed: letters, digits, . _ / : @ -; must start with a letter or digit)" >&2; return 1; }
  printf '%s\n' "$v"
}
