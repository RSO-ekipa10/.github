#!/usr/bin/env bash
# Tries the steps of service-ci-cd.yml that keep something wrong out of prod: what a pull request may do to the contracts and
# migrations, what a manual run may release, and what is missing or not allowed. Needs yq (mikefarah), jq, git and perl.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
flow=$root/.github/workflows/service-ci-cd.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
wrong() { echo "::error::$1"; failed=1; }

# step <job> <name>: its script
step() {
  name=$2 yq ".jobs.$1.steps[] | select(.name == strenv(name)) | .run" "$flow" > "$work/step.sh"
  [[ -s "$work/step.sh" ]] || { echo "::error::the job $1 has no step \"$2\""; exit 1; }
}
# try <exit code> <what> <text the output has to hold> <setting>...: runs the step taken last
try() {
  local code=$1 what=$2 says=$3 got=0
  shift 3
  rm -rf "$work/temp" && mkdir "$work/temp"
  (cd "${FOLDER:-$work}" && env RUNNER_TEMP="$work/temp" "$@" bash --noprofile --norc -eo pipefail "$work/step.sh") > "$work/output" 2>&1 || got=$?
  if [[ "$got" == "$code" ]] && [[ "$(< "$work/output")" == *"$says"* ]]; then
    echo "ok  $what"
  else
    wrong "$what: exit $got, expected $code with \"$says\": $(tail -n 3 "$work/output")"
  fi
}

# --- Who gets as far as the registry and prod -------------------------------------------------------------------------
condition() { yq ".jobs.$1.if" "$flow" | tr -s ' \n' ' '; }
for part in "github.event_name == 'push'" "github.ref == 'refs/heads/main'"; do
  [[ "$(condition build)" == *"$part"* ]] || wrong "the job build no longer asks for $part"
done
[[ "$(condition test)" == "github.event_name != 'workflow_dispatch' || github.ref != 'refs/heads/main'"* ]] \
  || wrong "a manual run on a branch skips the tests, which counts as passed"
[[ "$(yq '.jobs.test.steps[0].if' "$flow")" == "github.event_name == 'workflow_dispatch'" ]] || wrong "the tests no longer begin by refusing a manual run"
[[ "$(yq '.jobs.build.needs' "$flow")" == *test* ]] || wrong "images are built without waiting for the tests"
for job in release deploy; do
  [[ "$(condition "$job")" == *"github.ref == 'refs/heads/main' && ( (github.event_name == 'push' && needs.test.result == 'success' && (needs.build.result == 'success' || !inputs.build-image)) || github.event_name == 'workflow_dispatch')"* ]] \
    || wrong "the job $job runs for something else than a tested push to main or a manual run on main"
  [[ "$(yq ".jobs.$job.steps[] | select(.name == \"Host-dependent values (prod)\") | .env.REQUIRE_HOST" "$flow")" == true ]] \
    || wrong "the job $job goes on without the public host"
done

[[ "$(yq '.jobs.test.steps[] | select(.uses == "actions/upload-artifact*") | .continue-on-error' "$flow")" == true ]] \
  || wrong "a report that cannot be uploaded stops the release"

step test "A manual run starts on main"
try 1 "a manual run on a branch" "only from main"

step test "Check the inputs"
try 0 "a plain service" "" SERVICE=web NAMESPACE=prod RELEASE=true MORE_VALUES=false
try 1 "a value that would stand in a public file" "do not work with release" SERVICE=web NAMESPACE=prod RELEASE=true MORE_VALUES=true

step release "Host-dependent values (prod)"
host=(HOST_VALUES='env.AUTH_ISSUER=https://{host}/realms/chance')
try 0 "host values" "env.AUTH_ISSUER=https://chance.example/realms/chance" "${host[@]}" PUBLIC_HOST=chance.example REQUIRE_HOST=true
try 1 "no public host in prod" "public-host is empty" "${host[@]}" PUBLIC_HOST= REQUIRE_HOST=true
try 1 "an image from the host values" "may not set image.tag" HOST_VALUES='image.tag={host}' PUBLIC_HOST=chance.example REQUIRE_HOST=true

mkdir "$work/bin"
cat > "$work/bin/gh" << 'EOF'
#!/usr/bin/env bash
[[ "$STATUS" != none ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
echo "$STATUS"
EOF
chmod +x "$work/bin/gh"
for job in release deploy; do
  step "$job" "A manual run $job""s only a commit of main"
  manual=(PATH="$work/bin:$PATH" GITHUB_REPOSITORY=org/web SHA=1 GITHUB_SHA=2)
  try 0 "$job: an older commit of main" "" "${manual[@]}" STATUS=ahead
  try 1 "$job: a commit that was never merged" "is not on main" "${manual[@]}" STATUS=diverged
  try 1 "$job: a commit nobody knows" "not found" "${manual[@]}" STATUS=none
done

# --- Contracts and migrations -----------------------------------------------------------------------------------------
step test "Contracts and migrations work with the version before"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
service=$work/service
git init --quiet --initial-branch=main "$service"
mkdir -p "$service/migrations/shared" "$service/contracts"
echo 'CREATE TABLE shared.links (id uuid PRIMARY KEY, title text);' > "$service/migrations/shared/001_links.sql"
echo 'openapi: 3.1.0' > "$service/contracts/internal.openapi.yaml"
git -C "$service" add -A && git -C "$service" commit --quiet --message base
base=$(git -C "$service" rev-parse HEAD)
# pull <exit code> <what> <text the output has to hold> <change, run in the repository>: HEAD becomes the merge of a pull request
pull() {
  local branch merged
  git -C "$service" reset --quiet --hard "$base"
  (cd "$service" && eval "$4")
  git -C "$service" add -A && git -C "$service" commit --quiet --allow-empty --message change
  branch=$(git -C "$service" rev-parse HEAD)
  merged=$(git -C "$service" commit-tree "$branch^{tree}" -p "$base" -p "$branch" -m merged)
  git -C "$service" reset --quiet --hard "$merged"
  FOLDER=$service try "$1" "$2" "$3" OASDIFF_IMAGE=none
}
pull 0 "nothing about contracts or migrations" "" "touch other"
pull 0 "a new table" "New migrations" "echo 'CREATE TABLE shared.more (id uuid); ALTER TABLE shared.more ALTER COLUMN id SET NOT NULL;' > migrations/shared/002_more.sql"
pull 0 "a new column with a default" "New migrations" "echo \"ALTER TABLE shared.links ADD COLUMN kind text NOT NULL DEFAULT 'a';\" > migrations/shared/002_kind.sql"
for statement in "RENAME COLUMN title TO name" "DROP COLUMN title" "ADD COLUMN kind text NOT NULL" "ALTER COLUMN title TYPE varchar(5)" "ENABLE ROW LEVEL SECURITY" "FORCE ROW LEVEL SECURITY"; do
  pull 1 "an old table: $statement" "the version before may fail on this" "echo 'ALTER TABLE shared.links $statement;' > migrations/shared/002_change.sql"
done
pull 0 "the same with its reason" "Accepted: migrations/shared/002_change.sql" "printf -- '-- contract: nobody reads it since 0.4.0\nALTER TABLE shared.links DROP COLUMN title;\n' > migrations/shared/002_change.sql"
pull 1 "a comment in an old migration" "001_links.sql changed" "echo '-- links' >> migrations/shared/001_links.sql"
pull 1 "an old migration under another name" "001_links.sql removed" "mv migrations/shared/001_links.sql migrations/shared/001_all_links.sql"
pull 1 "a contract that is gone" "contracts/internal.openapi.yaml removed" "rm contracts/internal.openapi.yaml"
pull 0 "the same, accepted in this pull request" "Accepted: contracts/internal.openapi.yaml removed" \
  "rm contracts/internal.openapi.yaml; echo 'contracts/internal.openapi.yaml removed # nobody calls it' > contracts/accepted-breaks.txt"

exit "$failed"
