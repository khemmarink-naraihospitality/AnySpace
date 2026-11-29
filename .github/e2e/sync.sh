# Shared by the AnySpace end-to-end check (source it from bash).
# The jobs hand each other the test session's ID and password over branches of this
# repository named e2e-<job>. A password only ever travels encrypted to the RSA key of the
# job that will use it, so the public branches hold nothing anyone else could use.
: "${REPO:?}" "${RUN:?}" "${RUNNER_TEMP:?}"
command -v cygpath >/dev/null 2>&1 && RUNNER_TEMP=$(cygpath -u "$RUNNER_TEMP")
PUB="$RUNNER_TEMP/pub"; ST="$RUNNER_TEMP/state"
mkdir -p "$PUB" "$ST"; echo "$RUN" > "$PUB/run.txt"

# publish <branch> [dir]: force-push the dir (default: the job's own pub dir) as that branch.
publish() {
  local d; d=$(mktemp -d)
  cp -R "${2:-$PUB}"/. "$d"/ && echo "$RUN" > "$d/run.txt"
  ( cd "$d" && git init -q && git checkout -q -b "$1" && git add -A &&
    git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "$RUN" &&
    git push -q --force "https://x-access-token:${GH_TOKEN}@github.com/${REPO}.git" "$1" )
  local rc=$?; rm -rf "$d"; return $rc
}

# fetch_file <branch> <file>: print the file when the branch belongs to this run.
fetch_file() {
  local d rc=1; d=$(mktemp -d); git -C "$d" init -q
  if git -C "$d" fetch -q --depth 1 "https://github.com/${REPO}.git" "$1" 2>/dev/null &&
     [ "$(git -C "$d" show FETCH_HEAD:run.txt 2>/dev/null)" = "$RUN" ]; then
    git -C "$d" show "FETCH_HEAD:$2" 2>/dev/null && rc=0
  fi
  rm -rf "$d"; return $rc
}
