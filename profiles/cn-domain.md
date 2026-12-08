# Profile: cn-domain

Repos: memora-domain, maestro-domain, agent-connect-domain

Cloud-native domain repos built on the shared foundation Makefile. Read the repo's own
CLAUDE.md first where one exists — it wins over this file.

## Hermetic checks (worker, parallel)

**memora-domain** (Go) — there is no root `go.mod` and no root `fmtchk` target. Every
building block is its own module: a service (`services/<svc>` or nested, such as
`services/recall/<svc>`) or a library under `libs/`. For each changed file, find its
nearest `go.mod` and run from that directory:
- `go vet ./...` and `golangci-lint run`
- `make fmtchk` only if that module's own `Makefile` defines it; otherwise `test -z "$(gofmt -l .)"` (`gofmt -l` exits 0 even when it lists files; empty
  output is the pass condition)
- `CN_INCLUDE_ONLY_MAKEFILE_PATHS="<dir relative to the repo root>" make test` from the
  repo root, where `<dir>` is the nearest ancestor of the change that has a `Makefile`
  (some modules, such as `libs/clients/go/clients/*`, have none). With no Makefile, run
  `go test ./...` in the `go.mod` directory. Unscoped `make test` runs every building
  block, so always scope it, and treat "no building blocks matched" as a setup error,
  not a pass.
- `make terraform-fmt-check` when `.tf` files changed (`make terraform-fmt` rewrites files; use it only to fix a failure)
- Specs: `make lint` and `make breaking` in `specs/` when protos changed

**maestro-domain** (Java + Go):
- There is no root `pom.xml`. Run Java checks per module, from the module directory
  (e.g. `services/conversations-service`): `mvn spotless:check`, `mvn checkstyle:check`,
  `mvn test`
- Go services: per-service `make test`, plus `make verify` where the service defines it
  (voice-adapter, messaging-adapter); check the service Makefile first
- `make lint-openapi` exists only in `services/conversations-service`; run it there when
  OpenAPI changed

**agent-connect-domain** (Go):
- `CN_INCLUDE_ONLY_MAKEFILE_PATHS="<service dir>" make test` from the repo root. It runs
  `go test ./...` inside the Dockerfile build stage, and for config-service it also checks
  that `internal/api/api.gen.go` matches the spec.
- That `go test` step is a Docker layer, so a re-run can pass from cache without running a
  test. The evidence must say the step ran (not `CACHED` in the plain build log), or the
  run must use `--no-cache`.
- Services import `libs/*` through a go.mod `replace` (config-service, messaging-invoker
  and voice-stream take `libs/agentconfig`). If `main` changed a replaced library after a
  branch's last hermetic run, earlier results don't cover it. Re-run `make test` on the
  branch with `main` merged in. GitHub's "mergeable" only rules out textual conflicts.

## Suppressions

Globs: `*.go` `*.java`
Patterns: `//nolint` `@SuppressWarnings` `// CHECKSTYLE:OFF`

Worker rule (copy into the task spec):

Do not add `//nolint`, `@SuppressWarnings`, or `// CHECKSTYLE:OFF` to make a linter pass.
If a rule cannot be satisfied, report it as a finding and `ask` the coordinator rather
than suppressing it.

## Validation kinds (shared resource, serial)

| Kind | memora-domain | maestro-domain | agent-connect-domain |
|---|---|---|---|
| local-stack | `make up` (compose + LocalStack) | `make local` (stops any running local environment first: check for one and ask before restarting) | no `make up` for config-service; use the ad-hoc LocalStack harness below |
| api | `scripts/api-tests/*.sh <local\|dev\|stage\|prod>` — `prod` only for `get-*` and `list-*` | `ijhttp -e local -v requests/http-client.env.json requests/<file>.http` — never `prod`. `local` only: `authToken` exists only for `local` and there is no private env file, so `dev`/`stage` calls cannot authenticate; mark those `unverified` | against the LocalStack harness only (deployed ingress is VPC-only) |
| component | Temporal `MemoraDomainTestSuite` via `services/common/test-worker` | `services/test-worker` | not yet available |
| dev-deploy | `dev-deploy` PR label → Buildkite → Harness; track with the repo's `dev-deploy` skill. **`manual`**: the label changes the shared dev environment, so the user applies it (the coordinator only after explicit confirmation); `make dev-deploy` is a break-glass path | none (CI-only): `make git-create-and-push-dev-branch` force-pushes the dev branch; never run it locally | none — no dev-only path; `main` deploys to every environment |
| deploy-status | Harness MCP, `beacon deploys <svc> --env <env> --since 1d` | Harness MCP | Harness MCP (see "Finding the leaf applies" below); ECS service status |
| observe | Grafana MCP (metrics), ClickHouse `otel_twlo.otel_logs` (logs) | Grafana MCP, ClickHouse | CloudWatch / ClickHouse logs for the service |

Prefer the Grafana MCP over WebFetch for dashboards and queries.

**Local stacks are machine-global, not per worktree.** memora's compose project is
named `memora` with fixed container names, so `make up` from a bucket worktree replaces
a stack started from another checkout, and `make down` removes it. maestro's `make local`
stops any running local environment first. Before either, look for a running stack
(`docker ps --filter label=com.docker.compose.project=memora`; for maestro, its running
services) and read its working directory (`docker inspect` label
`com.docker.compose.project.working_dir`). Reuse it only if that directory is inside the
bucket's worktree; otherwise ask the user before replacing it.

`get-*` and `list-*` against `prod` return real customer data. Prefer `dev` or `stage`;
if `prod` is needed, ask first, use `list-stores`/`get-store` or counts, and never paste
response bodies into `Evidence`.

**Never send a mutating request to `prod`.** In memora, only `get-*` and `list-*` scripts
may run against `prod`; `create-*`, `patch-*`, `delete-*`, `import-profiles.sh`,
`recall.sh` (a POST) and the k6 scripts in `scripts/api-tests/load/` write data. Every
maestro `requests/*.http` file contains POST (some also PUT or DELETE) and `ijhttp` runs
the whole file, so none of them runs against `prod`; do not write an ad-hoc GET-only file
for it either. Run mutating checks against `local`, `dev`, or `stage`, and make any prod
check a read-only query.

**Merging is never a validation step.** In agent-connect-domain the orchestrator deploys
`main` to dev, stage, and prod, so a merge is a production release, not a check.

### agent-connect-domain: config-service on LocalStack

No `make up` serves config-service, but a scripted LocalStack run validates its API end to
end. Dispatch it to an Orca worker in the bucket's own worktree, synced to
`origin/<branch>`. Keep the scripts and captures in the session scratchpad, never in the
repo.

- **Isolation.** A dedicated Docker network, with every container, the network and the
  image named by one random suffix (`cs-v1-<suffix>-*`). Publish no host ports. Never touch
  a container you didn't start.
- **Images.** LocalStack from `docker-cache.artifacts.twilio.com/docker.io/localstack/localstack:4.14.0`,
  per `AGENTS.md`. Build the service with its own Dockerfile from its directory:
  `docker build --build-context libs=../../../libs -t cs-v1-<suffix> .`
- **AWS calls.** Only `awslocal` through `docker exec` into the LocalStack container. Never
  `aws` on the host and no profile, so nothing can reach real AWS.
- **Table.** Copy the schema from `iac/terraform/modules/control-plane-config/main.tf`:
  hash `pk` (S), range `sk` (S), GSI `GSI1` on `gsi1pk`/`gsi1sk` (S), projection ALL,
  pay-per-request. Name it `<anything>.AgentConnectConfig.v1`.
- **KMS.** A symmetric key from `awslocal kms create-key`, whose ARN goes in
  `CONFIG_FIELD_ENCRYPTION_KEY_ARN`. Decrypt checks use the encryption context exactly as
  `libs/agentconfig` builds it: read `EncryptionContext` in `credential.go`; don't assume
  the key names.
- **Service env.** `CONFIG_TABLE_NAME`, `CONFIG_FIELD_ENCRYPTION_KEY_ARN`,
  `AWS_ENDPOINT_URL=http://<localstack>:4566`, `AWS_REGION=us-east-1`, dummy
  `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`. Leave `OTEL_EXPORTER_OTLP_ENDPOINT` unset.
  Wait for `/health` and the `listening` log line.
- **Requests.** From a container on the same network (LocalStack's own has curl). Each one
  sets `X-Pre-Auth-Context: AC` + 32 lowercase hex, as the Domain Gateway would. Use a
  second account for isolation checks (404, foreign page tokens). Assert status, error
  `code` and headers in the script, never by eye.
- **Secrets.** Use a distinctive plaintext per credential, then grep every response body
  and the container logs for each plaintext, each ciphertext and `clientSecret`. Evidence
  writes `<redacted>`, never the value.
- **Eventual consistency.** GSI1 reads (the in-use check on Delete) need a short retry.
- **Fidelity limit, stated in the evidence.** LocalStack KMS doesn't enforce the real key
  policy or the Encrypt-only task role. IAM, the Domain Gateway and the ECS environment
  aren't exercised.
- **Teardown.** Remove the containers, the network and the image by suffix, and show
  `docker ps -a` and `docker network ls` filtered to the suffix are empty.

A check a worker adds beyond the agreed list is a finding, not a failed check. Record it in
`Evidence` and ask the user whether to fix it before merge.

### agent-connect-domain: finding the leaf applies

IaC and service deploys run as leaf pipelines under the orchestrator.

- **Scope.** Org `cloudnativeplatform`, project `agent_connect_domain`. Orchestrator
  pipeline `agent_connect_domain_pipeline_orchestrator`. Its matrix tuples name each ring's
  IaC pipelines (`iac_terraform_infrastructure_<env>_us_east_1_cell_0`) and service
  pipelines (`ecs_config_service_deploy`), and its stage nodes give each ring's start and
  end times.
- **Leaf apply.** List executions of the leaf pipeline (`harness_list`, resource
  `execution`, filter `pipeline_id`). The apply is the run whose `ledger-id` tag is the
  **full 40-character merge SHA** and whose start time falls inside that ring's window.
  Record its execution id and URL.
- **PR plans aren't applies.** A 12-character `ledger-id` marks a PR plan run.
- **Squash merges.** `main` squash-merges, so post-merge checks run on the merge commit.
  Stamp that commit as `Validated-at` once
  `git diff <branch head> <merge commit> -- <bucket's paths>` is empty, and say so in
  `Evidence`.
- **Branch moved after a plan check.** When a branch merges `main` or regenerates docs
  after its PR plans ran, diff only the bucket's target files between the planned SHA and
  the new head. If nothing but READMEs changed, the plan check still holds: say so rather
  than triggering new plan runs.

## Preflight

Check presence by name only — `[ -n "$VAR" ]`, `test -f <path>`, `command -v <tool>`.
Never print a value and never read `.env` files.

- AWS SSO: `aws sts get-caller-identity --profile <profile>` (memora: `memora-dev`)
- Twilio creds for `api` checks: `TWILIO_ACCOUNT_SID_<ENV>`, `TWILIO_AUTH_TOKEN_<ENV>`
- Grafana MCP authenticated (re-auth with `/mcp` when expired)
- Harness MCP authenticated, or `beacon` installed — otherwise deploy completion can
  only be inferred from the running version, and the verdict must say so
- Temporal Cloud access for `component` checks on dev

## Review standards

Reviewer-facing judgement rules for `deepreview-branch` and the manifest reviewers — calls no
hermetic check can make. One rule per `- ` bullet; no bullets means this section is empty and
readers skip it. Added over time by `/manifest-retro`.

_(No standards recorded yet.)_

## Gotchas

- **ClickHouse query shape.** Wide queries time out on the prod datasource. Use the
  fast shape and keep the window narrow:
  `WHERE TimestampTime >= now() - INTERVAL 10 MINUTE AND ServiceName = '<svc>' AND
  ServiceVersion LIKE '<ver>%' AND Body = '<exact message>'`. Use the `ServiceVersion`
  column, not `ResourceAttributes[...]`; avoid `Body LIKE '%…%'`.
- **Always filter `DeploymentEnv`.** The prod datasource also holds ephemeral-stack logs.
- **Traffic timing.** Some behavior only appears under real load (memora's :00/:30
  bursts); dev does not reproduce it. Write those as `wait` checks, not `auto`.
- **agent-connect-domain ingress is VPC-only.** Deployed services cannot be curled from
  a laptop; verify through Harness/ECS status and logs.
- `gh`, `git push`, and calls to the specific hosts a check needs (Harness, Grafana,
  ClickHouse, the target environment) hit a TLS cert error inside the sandbox. Retry
  those with `dangerouslyDisableSandbox` once they fail; do not disable the sandbox for
  other commands up front.
- **agent-connect-domain sandbox limits.** The Docker socket is blocked, so `make test`,
  `make build` and every `docker` call need the sandbox disabled. The checked-in
  `.claude/settings.json` can't be written by git inside the sandbox: a checkout, merge or
  rebase across commits that change it fails halfway and leaves a partial tree. Run those
  outside the sandbox from the start, with the user's approval, and never run what the
  file defines. Go builds in the sandbox need `GOCACHE=~/.cache/go-build`.
- **A fix moves the stack.** When validation turns up a bug and the fix lands on a parent
  bucket's branch, re-stamp that bucket's `Validated-at` only for the checks re-run on the
  new head. Children stacked on it then need a rebase onto it (own stacks:
  `--force-with-lease` pinned to the old head), and their verdicts are selected again.
- Check live state (Jira, PR, deploy) before trusting the manifest — it can be stale.
- Env-var/override PRs are separate from code PRs.

## Evidence

Query text plus the result rows or numbers it returned, deploy execution URLs, and the
running version observed. A screenshot is optional, never required.

## Teardown

Tear down a local stack only if this session started it: memora `make down`, maestro
`make stop` (maestro has no `down` target), agent-connect the harness's containers,
network and image by suffix. Deployed dev changes stay; record what was deployed.
