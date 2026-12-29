# RSO-ekipa10/.github

Shared files of the RSO-ekipa10 organization (project Chance).

| Path | What it is |
|---|---|
| `profile/README.md` | The organization profile on <https://github.com/RSO-ekipa10> (in Slovenian) |
| `.github/workflows/service-ci-cd.yml` | The shared CI/CD pipeline that every service repository calls |
| `.github/workflows/lint.yml` | Lints this repository's workflows on pull requests and on `main` |
| `workflow-templates/` | Starter workflow for a new service, offered under *Actions > New workflow* in the organization's repositories |
| `PULL_REQUEST_TEMPLATE.md` | Default pull request checklist for repositories that have none of their own |
| `.github/dependabot.yml`, `.github/CODEOWNERS` | Weekly action updates; the team members who own the pipeline |

## The shared pipeline

Every service has a short `.github/workflows/ci-cd.yml` with a single job, `pipeline`, that calls `service-ci-cd.yml`. The branch ruleset requires its check `pipeline / test`.

| Event | Jobs | What happens |
|---|---|---|
| Pull request | `test` | workflow lint, a check that contracts and migrations work with the version before, `npm ci`, lint, type check, unit tests with coverage (kept as the artifact `test-reports`), the integration tests where a service asks for them (`integration-tests: true`), `helm lint` and a schema check of the chart with the dev and prod values, a check that the prod values hold no local address, image build without a push |
| Push to `main` | `test` → `build` → `release` | the image is built once and pushed to Docker Hub as `sha-<full commit SHA>`; the new version (this commit's chart and exactly that image, by digest) is written into the repository [`deployments`](https://github.com/RSO-ekipa10/deployments), from where Argo CD brings it into the cluster |
| Manual run (`workflow_dispatch`) | `release` | releases the image of an earlier commit of `main` again (input `sha`) without building it; the commit must be on `main` and its image on Docker Hub. Started on another branch it fails, since a skipped `pipeline / test` would count as a passed one |

### Releasing a version (`release`)

With `release: true` a merge never touches the cluster, so it works while the cluster is stopped; the cluster catches up at its next start. The job writes one file, `apps/versions/<service>.yaml` in `deployments`:

```yaml
revision: <the commit; Argo CD takes the chart from it>
parameters:   # what "--set-string" is for Helm
  - { name: image.digest, value: "sha256:...", forceString: true }
  - { name: env.AUTH_ISSUER, value: "https://<host>/realms/chance", forceString: true }
```

- The caller passes `release-client-id: ${{ vars.RELEASE_APP_CLIENT_ID }}` and the secret `release-app-key: ${{ secrets.RELEASE_APP_KEY }}`: a GitHub App of the organization that may write into `deployments` and nowhere else. Each run gets a token for an hour.
- The write names the file it replaces, so two runs never overwrite each other unseen: when GitHub refuses it because something changed in between, the job reads the file again and repeats, six times at most. The same after any other failure of GitHub. A version that is there already is not written again.
- `host-values` work as below. `set-values` and `secret-values` are refused, because the file is public.
- To take prod back, revert the commit in `deployments`, or run the workflow by hand with the older `sha`. The second way takes the chart of that commit with the `host-values` of today, so after a change of those only the first one is right. A version whose smoke test fails is taken back by `deployments` itself.
- The smoke test needs Argo CD's hook next to Helm's ("What a service repository needs").
- The caller keeps `id-token: write`: GitHub refuses the call when any job of this workflow asks for more than the caller grants, also one that is skipped.

### Deploying from the pipeline (`deploy`)

A caller without `release` deploys with Helm from the job `deploy`: `helm upgrade` to the `prod` namespace on AKS with `--rollback-on-failure --wait`, then `helm test`; a failed smoke test rolls the release back to the previous revision. It needs a running cluster, and the login to Azure is open to the repository `deployments` only, so a service that wants it back needs its own federated credential (repository `infrastructure`) first.

The deploy logs in to Azure with OIDC (no stored cloud password), runs in the GitHub environment `production` (only `main` may deploy) and never runs two deploys of one service at the same time. If an earlier deploy was interrupted and left the Helm release stuck in `pending-*`, it stops before changing anything and prints the command that fixes it.

Queued runs: a newer push to a pull request cancels its older run. On `main` (pushes and manual runs) a newer run never cancels a running one, but GitHub keeps only one waiting run per group: a newer run replaces the waiting one, so the newest commit wins. An old run of `main` that somebody starts once more (*Re-run*) releases nothing when prod has a newer commit already; going back is what a manual run with an older `sha` is for. A replaced merge is not built (it shows as cancelled) and its changes ship with the newer commit. A manual run from another branch has its own group and deploys nothing.

### Application settings

An organization secret named after the service (for example `MARKETS_ENV`, lines of `KEY=value`) becomes the Kubernetes Secret `<service>-env`. With `release` the repository `deployments` does that, for all services at once; what follows is about the job `deploy`. Without the secret the Secret is left as it is.

- Only secret settings go there; everything else belongs in `values-prod.yaml`. The deploy masks every single value in its log, so an ordinary short value would disappear from the whole deploy log.
- The deploy writes a hash of the whole secret (never the values) into the Pod annotation `checksum/app-env`, so the Pods restart exactly when a setting changes.
- A rollback (after a failed smoke test, or a manual run with an older `sha`) restores the image and the chart only. The Secret keeps its current settings: to undo a settings change, change the organization secret back and run the workflow by hand.
- When the Helm upgrade or the smoke test fails, the deploy job prints why before any rollback step runs: the release's Pods with their last events, the namespace's `FailedScheduling` events, and for every node what it offers against what its Pods request (most often the answer is a node without room). The step only reads, never a Secret, and cannot fail the run; a read the deploy identity is not allowed (nodes are cluster-wide) is skipped with a note.

### Settings that depend on the public address (`public-host`, `host-values`)

Values such as the token issuer (`https://<host>/realms/chance`), Keycloak's own address and the return and checkout URLs depend on the gateway's public host, which is no literal in a service. They stay empty in `values-prod.yaml` (a service without them stops at start instead of answering 401 or redirecting to localhost) and the pipeline fills them in from one organization variable, `PUBLIC_HOST` (a host name only: `chance.example.org`, no scheme, port or path). Each caller lists its own keys:

```yaml
    with:
      public-host: ${{ vars.PUBLIC_HOST }}
      host-values: |
        env.AUTH_ISSUER=https://{host}/realms/chance
```

- Each `KEY=TEMPLATE` line becomes `--set-string KEY=<template with {host} replaced>` for the chart checks with the prod values and for the deploy; the dev values keep their local addresses. Empty lines and lines starting with `#` are skipped.
- The step "Host-dependent values (prod)" checks every line first: the host must be a lowercase name with a dot (no scheme, port or path), a key a value path (`env.AUTH_ISSUER`; `image`, `podAnnotations` and every key inside them are refused, the pipeline sets those itself), and a template may hold only letters, digits, `{host}` and `. _ ~ : / ? # @ % = + -` (so `--set-string` never splits it and the shell never reads it; a URL with `&` cannot be listed). The host values come before the pipeline's own values, so those always win.
- The deploy stops with "set the organization variable PUBLIC_HOST" when a repository lists `host-values` and the variable is missing. The test job (Dependabot and fork pull requests get no organization variables) then checks every line with the stand-in host `public-host.invalid` and warns. The chart's `values.schema.json` still refuses a key the chart does not have.
- The three copies of the step (test, release and deploy job) must stay equal: the `lint` workflow of this repository fails when they differ. It compares the whole step (script, `if:`, name, `env`) except the one `env` key that differs on purpose (`REQUIRE_HOST` here, `REQUIRE_VALUES` in "Deploy-time values (prod)") and without YAML comments; the same holds for the two other duplicated steps below.

### More prod values from organization variables and secrets (`set-values`, `secret-values`)

A chart value that is not host-based but must not be a literal in a public repository comes, one `KEY=VALUE` per line, from an organization variable through the input `set-values` (the value shows in the public run logs) or from an organization secret through the workflow secret `secret-values` (masked, never on a command line). Neither works with `release`, where every value stands in a public file, so no service uses them today. A contact address for the certificates would be passed like this:

```yaml
    secrets:
      secret-values: ${{ format('tls.issuer.acme.email={0}', secrets.ACME_EMAIL) }}
```

With `format()` the key stays in the caller even when the secret is missing, so the test job can name it and the deploy can stop on it; an organization secret holding the whole line would only give "No secret-values." when it is missing.

- The step "Deploy-time values (prod)" (in the test and the deploy job, right after "Host-dependent values (prod)"; `set-values` and `secret-values` reach only these two steps, through their own `env`) handles both. A `set-values` line becomes `--set-string KEY=VALUE`. A `secret-values` value is masked for the rest of the job (`::add-mask::`, since GitHub masks only the whole secret; `%`, CR and LF are escaped first as `%25`, `%0D`, `%0A`, as `@actions/core` does, so the runner registers the value as it is), written without a final newline to an owner-only file (`0600`, in `$RUNNER_TEMP/secret-values/`) and passed as `--set-file KEY=PATH`: Helm keeps the file content exactly (a final newline would become part of the value), so the shell never parses the value and Helm never splits it at a comma. The step prints the key only; a refused secret line is named by its number.
- What a value is, for both inputs: lines are split at line breaks (a value is one line) and trimmed at both ends, on purpose, so the CR of a secret saved with CRLF line ends or a space left over from pasting never becomes part of the value; the value is everything after the first `=` (so it may hold `=`) up to the trimmed end. A value therefore cannot end in a space or tab; in `secret-values` a space right after `=` is kept (`set-values` refuses spaces anyway).
- The order for the chart checks with the prod values and for the deploy: the host values, then `set-values`, then `secret-values`, then the pipeline's own values (`image.repository`, `image.tag`, `image.digest`, `podAnnotations.checksum/app-env`). Helm applies every `--set-file` after every `--set-string`, whatever the order on the command line, so each key may be listed once across `host-values`, `set-values` and `secret-values`, and never together with a key inside it (`env` and `env.AUTH_ISSUER`): such a line is refused. Since none of them may set `image`, `podAnnotations` or a key inside them, the pipeline's own values always win.
- The key rules of `host-values` apply: a key is a value path; `image`, `podAnnotations` and every key inside them are refused. A `set-values` value may hold only letters, digits and `. _ ~ : / ? # @ % = + -` (no comma, space, quote, `$` or brace).
- An empty value (the variable or secret is missing or not visible to the repository) stops the deploy; the test job warns and leaves the line out, so Dependabot and fork pull requests (no organization variables or secrets) still pass.
- Organization variables are not masked: a `set-values` value shows in the run logs of a public repository, in the environment of those two steps and in the caller's inputs. A value that must stay out of the public logs goes in `secret-values`.
- `secret-values` keeps a value out of the public logs only. Helm still stores it: in the release history (the release Secrets `sh.helm.release.v1.<service>.v<N>` in the namespace, shown by `helm get values`) and in the rendered objects (the gateway's Issuer carries the address in `spec.acme.email`), readable by everyone who may read Secrets or those objects in the namespace. Credentials (passwords, tokens, keys) therefore stay in `<SERVICE>_ENV` (the Secret `<service>-env`), which Helm never sees.
- The two copies of the step must stay equal; the `lint` workflow compares them.

### Prod values hold no local address

The step "Prod values hold no local address" (test job, after the chart lint) stops a chart whose prod values still point at a developer's machine. It reads the values exactly as the deploy passes them (the chart's `values.yaml`, `values-prod.yaml`, then the `host-values`, `set-values` and `secret-values` lines, then the image values): a copy of the chart in `$RUNNER_TEMP` gets one more template that prints `.Values` as JSON, and only that document is rendered (`helm template --show-only`). Subchart defaults are part of `.Values`, so they are checked too.

- Every string value holding a loopback or unspecified address as a whole token fails the job with its key path and value (`env.AUTH_ISSUER=http://localhost:8081/realms/chance`; a multi-line value shows only the lines with the address; a value from `secret-values`, or the copy of a `global.*` one in a subchart, is never shown). Caught: `localhost`, `localhost.localdomain`, `ip6-localhost`, `ip6-loopback`, a `.localhost` host, `127.x` in long and short forms (`127.0.0.1`, `127.1`), `0.0.0.0`, `0` as a URL host (`http://0:8080`), `::1`, `[0:0:0:0:0:0:0:1]`, `[::]`. Network ranges and look-alikes pass: `127.0.0.0/8`, `0.0.0.0/0`, `::1/128`, `localhostname`, `localhost.example.org`, `v127.1`, `127.1.2.3.4`, `fe80::1`, `std::vector`, `http://10:80`.
- A value that is right to be local (a sidecar or probe in the same Pod, a listen address) is listed in the chart folder's `prod-local-allow.txt` (`helm/prod-local-allow.txt`), one key path and a reason per line; empty lines and `#` lines are skipped, and a line without a reason fails:

  ```text
  # KEY.PATH                                   REASON
  grafana.sidecar.dashboards.reloadURL          the dashboard sidecar calls Grafana in the same Pod
  prometheus.scrapeConfigs.prometheus.static_configs[0].targets[0]   Prometheus scrapes itself
  ```

  Paths are written as the error prints them: keys joined with `.`, list items as `[N]`. A listed path whose value no longer holds a local address gives a warning (remove the line).
- The chart must not have its own template `templates/zz-ci-prod-values.yaml` (the check adds one of that name).

### Contracts and migrations work with the version before

During an update two versions of a service run on one database and answer the same clients, and the clients follow later. A change of the API or of the schema therefore takes two pull requests: the new beside the old first, the old away once nobody uses it. The step "Contracts and migrations work with the version before" (test job, pull requests only) compares the merge of the pull request with its base branch and fails when the version before, or a client of it, would break. It needs no secret, so it works for forks and Dependabot, and a pull request without such files passes it at once.

**Contracts.** The service's own OpenAPI files, `contracts/openapi.yaml` and `contracts/internal.openapi.yaml`, are compared with [oasdiff](https://github.com/oasdiff/oasdiff) (`breaking`). Refused: a path, a response field or an accepted value is gone, a request needs a new field, a limit got narrower, a response may hold an enum value the client has never seen. What oasdiff is not sure about is a warning. A new contract passes, a removed or renamed one fails. Any other `*.openapi.yaml` (`contracts/audit.openapi.yaml` in `web`, everything in `contracts/external/`) describes a service this one calls and is not compared.

**Migrations** (`migrations/**/*.sql`). A file that is on the base has run: it may not be changed, renamed or removed. Not even a comment may change, because the services store a checksum of the whole file and do not start when it differs. A new file is refused when it holds one of these and does not say why that is safe:

| Statement | What the version before does |
|---|---|
| `DROP` of anything but an index, a constraint or a `NOT NULL` | reads or writes what is gone |
| `RENAME`, `SET SCHEMA`, `ALTER COLUMN ... TYPE` | does not find it, or finds another type |
| `SET NOT NULL`, or a new `NOT NULL` column without a default | leaves the column empty in its inserts |
| `ENABLE ROW LEVEL SECURITY`, and `FORCE` for the owner of the table | does not name the tenant the policies ask for, so it finds no rows |

A table that the same pull request creates may be altered freely. The reason is a comment in the file, which also counts for its other statements:

```sql
-- contract: nothing has read or written this column since 0.8.0
ALTER TABLE shared.tenants DROP COLUMN created_by;
```

**An intended break** of a contract, or a change of an old migration (one that never got through anywhere, for example), is written down in `contracts/accepted-breaks.txt`: one finding per line exactly as the check prints it, then ` # ` and the reason. Empty lines and `#` lines are skipped, and a line without a reason fails. The log of the failed step has the lines ready to copy:

```text
# FINDING # REASON
GET /v1/orders/{id}/status API path removed without deprecation # its only caller reads /v1/orders/{id} since 0.4.0
migrations/004_prices.sql changed # it failed on every database, so none has recorded it
```

A line counts only in the pull request that adds it, so it is reviewed with its change and never covers a later one. Old lines may stay as a record.

**Not seen:**

- events: a service's tests hold what it sends against `contracts/asyncapi.yaml`, but nothing compares that file with the base
- `.proto` files (`trading` runs `buf breaking` on its own), and behaviour that changes behind the same contract
- a contract split over several files: a `$ref` into another file is refused
- a new constraint, unique index or trigger that refuses what the version before writes, and a dropped constraint it relied on (`ON CONFLICT`)
- a right or a row that is taken away: `REVOKE`, a new or narrower policy on an old table
- what a migration does to the rows (`UPDATE`, `DELETE`, `TRUNCATE`), how long it locks a table, and SQL put together in a string (`EXECUTE`)
- a GraphQL schema (`market-data`)
- whether a reason is true: that is for the review

The contract comparison before a push:

```sh
docker run --rm -v "$PWD":/repo:ro -w /repo docker.io/tufin/oasdiff:v1.46.0 breaking --flatten-allof origin/main:contracts/openapi.yaml contracts/openapi.yaml
```

### Third-party charts and CRDs before the chart (`prerequisite-manifests`, `prerequisite-charts`)

A repository whose chart needs other parts in the cluster (the gateway: the Gateway API CRDs, cert-manager and Traefik) lists them. With `release` the pipeline only checks them, and `deployments` installs the versions its `apps/values.yaml` names, so change both; without it the job `deploy` installs them before the repository's own chart:

```yaml
    with:
      prerequisite-manifests: |
        https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml sha256:<64 hex>
      prerequisite-charts: |
        # RELEASE NAMESPACE REPOSITORY CHART VERSION sha256:DIGEST VALUES-FILE
        cert-manager cert-manager oci://quay.io/jetstack/charts cert-manager v1.21.3 sha256:<64 hex> helm/cert-manager-values.yaml
        traefik gateway https://traefik.github.io/charts traefik 42.3.1 sha256:<64 hex> helm/traefik-values.yaml
```

- `prerequisite-manifests`: cluster-wide bundles without a chart (CRDs), one `URL sha256:DIGEST` per line, a plain `https://` URL. `prerequisite-charts`: one line per chart, fields separated by spaces: release, namespace, repository (an `https://` chart repository or an `oci://` registry path), chart, one exact version (no range), the sha256 of the chart archive, and a values file in the repository (or `-`). At most 4 of each.
- The step "Prerequisites (fetch and verify)" runs in the test and the deploy job (the two copies must stay equal; the `lint` workflow compares them). It checks every field, downloads each file (`curl --proto =https`, `helm pull`) and stops when its sha256 is not the pinned one, so a moved release file or a republished chart version never reaches the cluster.
- The test job then validates them with kubeconform (`-strict -ignore-missing-schemas`, like the chart itself; charts rendered with `--include-crds`). The schemas are kept for a week in the repository's cache, and one that GitHub refuses to hand out is asked for again, three times at most. CRDs are only parsed: kubeconform's Kubernetes schemas have none for `CustomResourceDefinition`.
- The deploy job, after the stuck-release check and before the application Secret:
  1. reads the history of every prerequisite release first: one stuck in `pending-*` stops the deploy before anything changes, with the fix (`helm rollback` to its last good revision, or `helm uninstall` when it was never deployed), as for the repository's own release;
  2. applies the manifests server-side (field manager `ci-cd`, `--force-conflicts`) and waits until their CRDs are Established;
  3. installs the charts in the order listed. Helm installs the CRDs of a chart's `crds/` folder only when they are missing and never upgrades them, so the pipeline applies that folder itself (`helm show crds`, server-side, then the wait) and runs `helm upgrade --install --skip-crds --create-namespace --rollback-on-failure --wait --timeout 5m` (a third-party part may have a namespace of its own; the repository's own namespace is still created by hand). A chart upgrade therefore brings its new CRDs too.

  The job's timeout grows from 25 to 55 minutes when prerequisites are listed.
- One owning repository per prerequisite: a CRD bundle or a release that two repositories list is changed back and forth on every deploy of either (`--force-conflicts` takes the fields over, and each `helm upgrade` applies its own values). A part that several charts need is listed by one repository, and the others rely on it.
- A rollback after a failed smoke test restores only the repository's own release; the prerequisites stay as installed. A manual run (`sha`) installs the prerequisites listed in the newest `ci-cd.yml` with the values files of the commit it deploys.
- The deploy summary gets a "Prerequisites" row when there are any. Dependabot does not see the pins: the caller bumps the version and the digest together (the gateway's README, "Update a prerequisite", has the commands).

### What a service repository needs

- `package.json` with the scripts `lint`, `typecheck` and `test` (the test runner runs once and accepts `--coverage`, for example `vitest run`) and a committed `package-lock.json`
- for `integration-tests: true`, also the script `test:integration`: tests against real neighbours (PostgreSQL, NATS, Keycloak) that start the containers they need themselves, for example with Testcontainers. The runner has a Docker daemon and no credentials, so the images must be public. A test that needs something the runner does not have skips itself
- a `Dockerfile` in the repository root. The image that is pushed is built with the argument `VERSION`, the full commit SHA: with `ARG VERSION` in its last stage the service can say which version it is (put it after the steps that take long, since it changes with every commit)
- its own OpenAPI files, where it has any, named `contracts/openapi.yaml` and `contracts/internal.openapi.yaml`, and its SQL migrations in `migrations/`: other names are not checked ("Contracts and migrations work with the version before")
- a public Docker Hub repository `<DOCKERHUB_USERNAME>/<service>`: the cluster and the image lookup of a manual run pull without credentials (set *Settings > Default privacy* on Docker Hub to Public before the first push, or create the repository as public by hand)
- a Helm chart in `helm/` with `values-dev.yaml` and `values-prod.yaml`, with:
  - the image values `image.repository`, `image.tag` and `image.digest` (the Deployment uses `repository@digest` when the digest is set, otherwise `repository:tag`)
  - `podAnnotations: {}` in `values.yaml`, rendered into the Pod template of the Deployment (`spec.template.metadata.annotations`, via `with .Values.podAnnotations` and `toYaml . | nindent 8`)
  - the Secret `<service>-env` mounted read-only as files, one per key, at `/run/secrets/app` (`defaultMode: 0400`, readable through the Pod's `fsGroup`, `optional: true` because the Secret exists only when the organization secret is set), with `SECRETS_DIR` pointing at that folder: the service reads a key's file before the environment variable of that name, so a secret never sits in the process environment. A third-party image that cannot read files keeps `envFrom` with the `secretRef` `<service>-env`, and its chart says why
  - a smoke test in `templates/tests/` that calls the service's health endpoint, with both hooks: `helm.sh/hook: test`, and `argocd.argoproj.io/hook: PostSync` with `argocd.argoproj.io/hook-delete-policy: BeforeHookCreation,HookSucceeded`, since Argo CD skips Helm's test hooks. A chart with one Argo CD hook needs them on all its hooks: Helm's are ignored then. The test tries several times, because the network rules of a new Pod hold a moment after it starts. It must not mount `<service>-env` or print its environment or configuration: `helm test --logs` writes to a public log
- organization settings visible to the repository: the variables `DOCKERHUB_USERNAME`, `RELEASE_APP_CLIENT_ID` and, for a repository that passes `host-values`, `PUBLIC_HOST`; the secrets `DOCKERHUB_TOKEN` and `RELEASE_APP_KEY`. Its `<SERVICE>_ENV` is visible to `deployments` only
- its name in `apps/values.yaml` of `deployments`
- no local address in the prod values, or the pod-local ones listed in `helm/prod-local-allow.txt` ("Prod values hold no local address")

### A chart without an image (`build-image: false`)

A repository that is only a Helm chart, such as the message broker (the official NATS chart plus a few templates), has no Node.js code and no image. It calls the same workflow with `build-image: false` (the default `true` is what every other service gets):

| Step | `build-image: true` (default) | `build-image: false` |
|---|---|---|
| Node.js steps of `test` (setup, `npm ci`, lint, type check, tests with coverage, the `test-reports` artifact) | run | skipped |
| Integration tests (`integration-tests: true`) | run when asked for | skipped |
| Workflow lint, check of contracts and migrations, Helm 4 check, chart lint and schema check, `helm test` hook check | run, the chart gets `image.repository` and `image.tag` | run, the chart gets no image values |
| Image build without a push (pull requests), Buildx | run | skipped |
| Job `build` (image built once, pushed to Docker Hub, digest) | on push to `main` | skipped |
| Image digest lookup of a manual run | runs | skipped |
| Jobs `release` and `deploy` | after `build` succeeded | after `test` succeeded (there is no `build` to vouch for it), without `image.*` values |

Unchanged: the job ids (`pipeline / test` stays the required check), the events, the permissions (the caller grants `id-token: write` to the `pipeline` job), the concurrency groups, the stuck-release check, the Azure login, `helm upgrade --rollback-on-failure --wait`, `helm test` and the rollback after a failed smoke test. A manual run redeploys the chart of that commit of `main` (input `sha`). The caller passes no `dockerhub-username`, `dockerhub-token`, `image-name` or `node-version` (they are not used), and the repository needs no `package.json`, `package-lock.json` or `Dockerfile`. The chart rules above still apply (`helm/` with `values-dev.yaml` and `values-prod.yaml`, a `helm test` hook), except that no image values are passed, so the chart must not require them, and `podAnnotations` and the Secret's mount (or `envFrom`) are needed only when the caller passes `app-env`. The output `image-digest` is empty.

## Changing the pipeline

A change goes through a pull request whose check `actionlint` passes, and a release tag (`v*`) can be made but not moved or deleted. Two rulesets enforce that; they are in `envs/prod/github.tf` of the repository `infrastructure`.

A caller pins the shared workflow to the commit SHA of a release tag, so a change on `main` reaches no service by itself (a caller with `@main` gets every merge at its next run). It goes out one repository at a time:

1. Merge it here and tag the merge commit: `git tag -a vX.Y.Z <sha> -m "Shared pipeline vX.Y.Z"`, then `git push origin vX.Y.Z`. A new input or check raises the minor number; a change that a caller has to follow raises the major one.
2. Move the pin in the callers, by hand as described below: only `deployments`, `infrastructure` and this repository have a Dependabot file, and none of them calls the workflow.
3. Merge it first in one caller that few others depend on, for example `payment-provider`, and watch its run on `main` through to the release. Then the others.
4. Something is wrong: revert the pin in the callers that have it. The others never saw the change.

The pin by hand:

1. `gh api repos/RSO-ekipa10/.github/commits/vX.Y.Z --jq .sha` (the commit SHA, also for an annotated tag)
2. in the service's `ci-cd.yml`: `uses: RSO-ekipa10/.github/.github/workflows/service-ci-cd.yml@<40-character SHA> # vX.Y.Z`

A tag can be moved, a commit SHA cannot, so the comment is only for people.

GitHub refuses a caller that passes an input the pinned commit does not have ("Invalid input"): the input `build-image` exists from the commit that added it, so a caller with `build-image: false` points at that commit or a later one. The same holds for `release`, `release-client-id`, `integration-tests`, `public-host`, `host-values`, `set-values`, `prerequisite-manifests`, `prerequisite-charts` and the secrets `release-app-key` and `secret-values`.

### Tool versions

Dependabot only moves the pinned actions of this repository. It does not see the tool versions in the `env` blocks: `HELM_VERSION`, `KUBECTL_VERSION`, `ACTIONLINT_IMAGE`, `KUBECONFORM_IMAGE` and `OASDIFF_IMAGE` in `service-ci-cd.yml`, and `ACTIONLINT_IMAGE` in `lint.yml`. Bump them by hand once a month (kubectl also when the cluster is upgraded; Helm stays on 4.x, ADR-047). For an image, look up the digest of the new tag, write `<tag>@<digest>` and let the `actionlint` check of the pull request pass:

```sh
docker buildx imagetools inspect docker.io/rhysd/actionlint:<tag> --format '{{.Manifest.Digest}}'
docker buildx imagetools inspect ghcr.io/yannh/kubeconform:<tag> --format '{{.Manifest.Digest}}'
docker buildx imagetools inspect docker.io/tufin/oasdiff:<tag> --format '{{.Manifest.Digest}}'
```

### Organization Actions policy (optional, not enabled)

SHA pinning and the short list of action owners are checked in review, not enforced. An organization owner can enforce both in *Organization settings > Actions > General > Policies*: choose "Allow RSO-ekipa10, and select non-RSO-ekipa10, actions and reusable workflows", allow GitHub's own actions (`actions/*`, `github/*`), allow the patterns `docker/*` and `azure/*` (plus `hashicorp/*` and `terraform-linters/*` for the infrastructure repository), and tick "Require actions to be pinned to a full-length commit SHA". Turn it on only after every service calls the shared workflow at a commit SHA instead of `@main`, and check that the next runs still start.
