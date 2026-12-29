#!/usr/bin/env bash
# Tries the step "Write the version" of service-ci-cd.yml against a GitHub that is only a few files and does not always answer.
# Needs yq (mikefarah), jq and git.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

yq '.jobs.release.steps[] | select(.name == "Write the version") | .run' "$root/.github/workflows/service-ci-cd.yml" > "$work/step.sh"
[[ -s "$work/step.sh" ]] || { echo "::error::the job release has no step \"Write the version\""; exit 1; }

# The history of the service: old, middle, new.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
git init --quiet --initial-branch=main "$work/service"
commit() { git -C "$work/service" commit --quiet --allow-empty --message "$1" && git -C "$work/service" rev-parse HEAD; }
old=$(commit old) middle=$(commit middle) new=$(commit new)
git -C "$work/service" checkout --quiet -b beside "$old"
other=$(commit other)

# Each call takes the next word of "answers": ok, 502, 409 or lost (written, but the answer does not arrive).
mkdir "$work/bin"
cat > "$work/bin/gh" << 'EOF'
#!/usr/bin/env bash
answer=ok
if [[ -s "$FAKE/answers" ]]; then
  answer=$(head -n 1 "$FAKE/answers")
  sed -i 1d "$FAKE/answers"
fi
case $answer in 502 | 409) echo "gh: HTTP $answer" >&2; exit 1 ;; esac
case "$*" in
  "api -X PUT repos/org/deployments/contents/apps/versions/web.yaml "*)
    [[ "$GH_TOKEN" == app ]] || { echo "gh: HTTP 403" >&2; exit 1; }
    blob=
    for field in "$@"; do case $field in sha=*) blob=${field#sha=} ;; esac; done
    if [[ -e "$FAKE/there.yaml" && "$blob" != blob ]]; then echo "gh: \"sha\" was not supplied (HTTP 422)" >&2; exit 1; fi
    for field in "$@"; do case $field in content=*) base64 -d <<< "${field#content=}" > "$FAKE/there.yaml" ;; esac; done
    if [[ $answer == lost ]]; then echo "error connecting to api.github.com" >&2; exit 1; fi
    echo https://github.com/org/deployments/commit/1 ;;
  "api repos/org/deployments/contents/apps/versions/web.yaml?ref=main "*)
    if [[ ! -e "$FAKE/there.yaml" ]]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    jq -rn --arg content "$(base64 "$FAKE/there.yaml")" '{sha: "blob", content: $content}' | jq -r "${@: -1}" ;;
  "api repos/org/web/compare/"*)
    [[ "$GH_TOKEN" == own ]] || { echo "gh: HTTP 403" >&2; exit 1; }
    range=${2##*/} base=${range%%...*} head=${range##*...}
    if ! git -C "$FAKE/service" cat-file -e "$base^{commit}" 2> /dev/null; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    if git -C "$FAKE/service" merge-base --is-ancestor "$base" "$head"; then echo ahead
    elif git -C "$FAKE/service" merge-base --is-ancestor "$head" "$base"; then echo behind
    else echo diverged; fi ;;
  *) echo "not expected: gh $*" >&2; exit 2 ;;
esac
EOF
chmod +x "$work/bin/gh"

# try <exit code> <the version of prod after it> <what> <event> <the commit released> <the version of prod before, or none> <answers>...
try() {
  local code=$1 after=$2 what=$3 event=$4 sha=$5 before=$6 got=0 there
  shift 6
  rm -rf "$work/there.yaml" "$work/temp"
  mkdir "$work/temp"
  printf '%s\0' --set-string env.AUTH_ISSUER=https://chance.example/realms/chance > "$work/temp/host-args"
  if [[ "$before" != none ]]; then printf 'revision: %s\nparameters: []\n' "$before" > "$work/there.yaml"; fi
  : > "$work/answers"
  if (($# > 0)); then printf '%s\n' "$@" > "$work/answers"; fi
  PATH="$work/bin:$PATH" FAKE=$work RUNNER_TEMP=$work/temp GITHUB_OUTPUT=$work/temp/output GITHUB_REPOSITORY=org/web GITHUB_EVENT_NAME=$event \
    GH_TOKEN=app OWN_TOKEN=own TARGET=org/deployments SERVICE=web SHA=$sha WITH_IMAGE=true IMAGE=docker.io/org/web DIGEST=sha256:1 RELEASE_PAUSE=0 RELEASE_SPREAD=1 \
    bash --noprofile --norc -eo pipefail "$work/step.sh" > "$work/output" 2>&1 || got=$?
  there=$(sed -n 's/^revision: //p' "$work/there.yaml" 2> /dev/null || true)
  # Everything prod starts with: the image that was tested, by its digest, and the host values.
  if [[ "$there" == "$sha" ]] && ! diff - <(yq '.parameters[] | .name + "=" + .value + " " + (.forceString | tostring)' "$work/there.yaml") > "$work/output" << END; then
image.repository=docker.io/org/web true
image.tag=sha-$sha true
image.digest=sha256:1 true
env.AUTH_ISSUER=https://chance.example/realms/chance true
END
    there="$there with other parameters"
  fi
  if [[ "$got" == "$code" && "$there" == "$after" ]] && { ((code != 0)) || grep -q '^result=' "$work/temp/output"; }; then
    echo "ok  $what"
  else
    echo "::error::$what: exit $got, prod is at ${there:-nothing}: $(tail -n 4 "$work/output")"
    failed=1
  fi
}
try 0 "$new" "a push brings its commit" push "$new" "$middle"
try 0 "$old" "the first version of all" push "$old" none
try 0 "$new" "an old run started once more leaves the newer version alone" push "$middle" "$new"
try 0 "$old" "a manual run may go back" workflow_dispatch "$old" "$new"
try 0 "$new" "a commit that failed and was taken back, released once more" push "$new" "$old"
try 0 "$new" "the version there is from a history that is gone" push "$new" "$(printf 'a%.0s' {1..40})"
try 0 "$new" "GitHub does not answer the read, the comparison and the write" push "$new" "$middle" 502 ok 502 ok ok 502
try 0 "$new" "GitHub does not answer the comparison of an old run" push "$middle" "$new" ok 502
try 0 "$other" "the version there is from a branch beside this one" push "$other" "$new"
try 0 "$new" "another commit at the same moment" push "$new" "$middle" ok ok 409
try 0 "$new" "the write got through and only its answer was lost" push "$new" "$middle" ok ok lost
try 1 "$middle" "a GitHub that stays away ends red" push "$new" "$middle" 502 502 502 502 502 502

exit "$failed"
