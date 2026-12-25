# blacksite-homelab

Infrastructure for one tailnet VM that hosts Bytebase and the renderverse backend services, plus the Cloudflare side of kelvinchong.dev. The VM can sit on AWS, GCP, Contabo or Tencent Cloud Lighthouse and moves between them as credits run out.

## The picture

- The renderverse SPA runs on Cloudflare Pages at `kelvinchong.dev` and `www.kelvinchong.dev`.
- ezbot is public through a Cloudflare tunnel at `ezbot.kelvinchong.dev`. cloudflared runs on the host network and sends it to kamal-proxy on `127.0.0.1:8090`, which routes by Host header to the ezbot container.
- ops-web at `ops.kelvinchong.dev` and Bytebase at `bytebase.kelvinchong.dev` are tailnet only. The DNS records are grey-cloud A records that hold the VM's tailnet IP. Caddy on the VM serves them on the tailscale0 address with DNS-01 certificates, and proxies ops-web to kamal-proxy.
- App databases live on Supabase free. Bytebase keeps its own metadata in Postgres on the VM.
- R2 holds the `portfolio` bucket (public at `assets.kelvinchong.dev`), `uploads`, and the private `backups` bucket that receives the daily Postgres dumps.
- One OpenTelemetry collector on the VM serves every app. Containers send OTLP to `http://host.docker.internal:4318`, and it exports their traces, metrics and logs, plus the host's metrics, every container's Docker stats and every container's logs, to Grafana Cloud's free tier. Grafana alert rules, which Terraform creates, notify a Discord channel when the VM or a container goes wrong.
- Kamal runs the renderverse containers behind one kamal-proxy, and autoheal restarts any of them that turns unhealthy.
- The VM has no inbound public ports. Tailscale SSH is the only way in.

## Who owns what

| Tool | Owns |
| --- | --- |
| Terraform | Anything behind an API: the VM and its tailnet DNS records, the cloud network, Tailscale policy and DNS, Cloudflare Pages, each app's Pages deploy token and generated secrets, R2 and the backup token, tunnel, DNS and zone settings, Bytebase instances and projects, the Grafana alert rules and their Discord contact point |
| Ansible | Anything on the VM's disk: packages, firewall, Tailscale join, Docker, the `deploy` user, Caddy, cloudflared, the OpenTelemetry collector, autoheal, Bytebase and the backup timer |
| Kamal | Each app's containers, from one config per image in `kamal/<app>/`, behind the kamal-proxy they share |
| renderverse CI | Building the app images and the SPA artifact and pushing them to GHCR. The Deploy renderverse workflow here deploys them |

## Layout

```
terraform/
├── modules/                    one module per resource group, no provider config
├── shared/                     stacks with no environment: tailscale, cloudflare (zone settings), grafana (alert rules)
└── prod/                       the production environment's stacks
    ├── aws/{network,ec2}/      one folder per cloud, one stack per service
    ├── gcp/{network,gce}/
    ├── tencent/lighthouse/
    ├── contabo/vps/
    ├── cloudflare/             platform: R2, the tunnel, the Caddy DNS and backup tokens
    └── apps/<app>/             each app's own resources: renderverse/{cloudflare,bytebase}
ansible/
├── inventories/<env>/          hosts.yml and group_vars/<group>/; each app is a group with app.yml and caddy.yml
├── roles/                      one role per concern
└── playbooks/                  site.yml with one play per group, backup.yml
kamal/<app>/<image>/            per image its Kamal config deploy.yml, one deploy.<environment>.yml per environment, and the production config files mounted into it; kamal/<app>/.kamal/secrets-common names the secrets they read
kamal/<app>/<site>/             per Pages site its config.json, copied into the site before it deploys
docs/runbooks/                  bootstrap, move-host, add-database, restore-bytebase
```

A staging environment would be a `terraform/staging/` and an `ansible/inventories/staging/` of the same shape.

Only one cloud holds a host at a time. Its compute stack (`prod/aws/ec2`, `prod/gcp/gce`, `prod/tencent/lighthouse` or `prod/contabo/vps`) takes `hosts = { <name> = { <type> = "...", subdomains = [...] } }`, where `<type>` is the cloud's own name for the VM's size: `instance_type` on AWS, `machine_type` on GCP, `bundle_id` on Tencent and `product_id` on Contabo. The stack creates the VM, waits for it to join the tailnet, and points `<subdomain>.kelvinchong.dev` at its tailnet IP. It finds the cloud's network by name with that cloud's own provider: the `blacksite` security group in AWS's default VPC, and the `blacksite` subnet in GCP. Contabo has no network, and Tencent's Lighthouse firewall template lives in `prod/tencent/lighthouse` itself, since its provider can't look one up by name.

## How changes reach production

Every apply runs in GitHub Actions. Open a pull request, read its plans and comment `/apply`. Apply infra applies them and merges the pull request. [Plan and apply a change](#plan-and-apply-a-change) walks through it. Never run `terraform apply` or `ansible-playbook` against production from a laptop: `main` is what production should match, so the next plan of that stack would undo the change and the next Deploy infra run would revert the host. State commands such as `terraform import` are the exception, and the bootstrap runbook says when to use them.

| Workflow | Runs on | What it does |
| --- | --- | --- |
| Plan infra | Every pull request opened, pushed to or reopened, and the `plan-all` label | Picks from `shared/tailscale`, `shared/cloudflare`, `shared/grafana`, `prod/cloudflare`, every app's infrastructure stacks and the active cloud's network and compute stacks, and every app's `bytebase` stack, in that order. `scripts/workflows/app-stacks.sh` finds the app stacks by folder: each folder under `prod/apps/<app>/` is one, and the `bytebase` ones are the database stacks. It keeps the stacks whose folder, a module they use or a module that module uses the pull request changes, adds, deletes or renames a file in, found by `scripts/workflows/changed-stacks.sh` from the pull request's file list. A change to `mise.toml`, `.mise.toml`, `mise.local.toml`, `.tool-versions`, `plan-infra.yml`, `reusable-terraform.yml`, the `r2-profile` action or the `cloud-login` action keeps every stack, because it changes the Terraform version or how every plan runs, and so does the `plan-all` label. Without `ACTIVE_CLOUD` it picks no cloud stack. A new push or `plan-all` label cancels the pull request's running Plan infra, so only the latest run sets the status. The `bytebase` stacks also need a host and a Bytebase workload identity, which preflight checks: without them, `plan-all` leaves them out, and a pull request that changes one fails `terraform/apply`. Plans each one with TF-via-PR at the pull request's head, stores the plan encrypted as a run artifact, and writes it to the run summary. Then sets the `terraform/apply` status. Skips pull requests from forks |
| Apply infra | A comment of exactly `/apply` on a pull request | Applies the stacks Plan infra planned for the pull request's head, one at a time, in that order, from their stored plans, and stops at the first failure. Once all are applied, passes `terraform/apply`, squash-merges the pull request, starts Deploy infra and comments on the pull request. See [Who can apply](#who-can-apply) |
| Deploy infra | Merges to `main` that touch `terraform/` or `ansible/`, Apply infra's merges, and manual runs | Runs `site.yml` over Tailscale SSH with the Caddy DNS token and R2 backup keys read from `prod/cloudflare`'s outputs, the tunnel token read from the Cloudflare API for the tunnel that `prod/cloudflare` creates, and the Grafana Cloud token. Skips while the active cloud has no host. It applies no Terraform |
| Backup | Manual runs | Runs `playbooks/backup.yml` and fails if a dump or the upload fails |
| Deploy renderverse | Manual runs | One workflow per app, `deploy-<app>.yml`, with a checkbox per service and site. It calls `reusable-deploy-app.yml`, which deploys the ticked services with Kamal and the ticked Pages sites. See [Deploy an app](#deploy-an-app) |
| Pre-commit, Commit Policy | Every pull request and push | Lint, formatting and commit message checks |

Plan infra and Apply infra share `reusable-terraform.yml`, which holds the stack credentials and the plan and apply jobs. Plan infra, only when it picks a `bytebase` stack, and Deploy infra share `reusable-preflight.yml`, which counts hosts and checks for the Bytebase workload identity. Every job that only reads runs in the `production-plan` environment, which holds read-only credentials: the plan jobs, and preflight on pull requests. A plan can still reach more than reads: `TAILSCALE_CI_OAUTH_*` are repository secrets, so any job can join the tailnet as `tag:infra-ci`, `APP_TF_VARS` holds the database password, and the read-only state token can download all state, which holds the Pages, DNS-edit and R2-write token values and the app secrets Terraform generates. That is accepted because only the owner can push to this repository, and pull requests from forks get no secrets. Every job that changes something runs in `production`, which holds the write credentials and only `main` can use: the apply jobs, preflight in Deploy infra, the Ansible run and Backup. Each app's deploy workflow runs in the app's own environment, such as `renderverse-production`. Plans run with `-lock=false`, because the read-only state token can't write the lock file. Deploy infra, Backup and the app deploys run only from `main` and share the `deploy` concurrency group, so they never run at the same time. Apply infra runs its workflow file from `main` and has its own `terraform-apply` group, so two applies never overlap, and a queued `/apply` and a queued deploy or backup can't cancel each other. GitHub keeps one running and one waiting run per group, so an `/apply` made while one runs and another waits replaces the waiting one, which GitHub cancels without a comment. Comment `/apply` again once the running one finishes if the cancelled one is still needed. An apply can run while Deploy infra, Backup or an app deploy runs. Every action is pinned to a commit hash, and Dependabot opens a monthly pull request for action and Terraform provider updates.

### Plan and apply a change

1. Open a pull request. Plan infra plans each stack it changes. Each plan job's check shows the plan's summary line, such as `Plan: 1 to add, 0 to change, 0 to destroy.`, and the run summary holds the full plan.
2. Read the plans. Plan infra sets the `terraform/apply` status on the pull request's head commit: success if the pull request changes no stack or every plan shows no changes, pending with a link to the plan run if a plan has changes, and failure if a plan failed or a changed `bytebase` stack can't be planned. Every push plans again and sets the status on the new head, so a plan always matches the commit it was made from. A pull request whose status is success needs no `/apply`: merge it by hand.
3. Comment `/apply`. Apply infra checks the pull request, then applies each planned stack from its stored plan. TF-via-PR plans again first and refuses a stored plan that no longer matches that new plan (`plan-parity`), such as after another change reached the same stack.
4. Applied and merged. Once every stack applied, Apply infra sets `terraform/apply` to success, squash-merges the pull request with its title as the commit subject, and starts Deploy infra, which runs `site.yml`. A merge made with the workflow's token doesn't start other workflows, so Apply infra starts Deploy infra itself. It merges only the head commit it applied, so a push after planning can't be merged unapplied. If an apply fails, it merges nothing and sets `terraform/apply` to failure. If the merge fails, such as when another required check hasn't passed, it comments, leaves `terraform/apply` at success, and you merge by hand.

Apply infra refuses a pull request that doesn't target `main`, such as one stacked on another pull request's branch, because it would merge applied changes somewhere other than `main`. Retarget it at `main` once the one below merges. If the pull request is behind `main`, Apply infra refuses it, because its plans would undo what `main` applied since. Rebase it onto `main`, let Plan infra plan again and comment `/apply` again. If an apply stops partway, the stacks it applied no longer match their stored plans, so re-run the Plan infra run for that commit from the Actions tab, read the new plans, and comment `/apply` again. A comment can't skip a stack: Apply infra applies every stack in the list Plan infra uploaded with the plans.

A pull request plans only the stacks it changes. To plan every stack, such as after `ACTIVE_CLOUD` changes and the new cloud's network stack has never been applied, add the `plan-all` label to the pull request. The label stays, so every later push plans every stack too.

A `bytebase` stack is applied by `/apply` like any other, before the merge, so before Deploy infra runs Ansible. A change that needs Ansible first, such as a new Bytebase setting a stack relies on, goes in its own pull request that merges first.

Merges no longer apply `main`, so nothing corrects drift on its own, such as a change made in a provider's console or an apply that stopped partway on a pull request that was then closed. To check for drift or re-apply `main`, open a pull request from `main` with any change, such as a line in a runbook, and the `plan-all` label. Plan infra plans every stack against production. A plan with changes shows the drift: comment `/apply` to put production back to `main`, or change the code to match.

Dependabot's pull request runs get no Actions or environment secrets. Plan infra lists stacks without secrets, so a Dependabot pull request that changes no stack and neither `plan-infra.yml` nor `reusable-terraform.yml` gets `terraform/apply` success. The monthly action update edits the pins in those two workflows, and a provider update changes stacks, so both select stacks and get failure: add the `plan-all` label to them. The label's run is yours, so it gets the secrets and plans every stack. A later push by Dependabot, such as a rebase, runs as Dependabot again, so remove the label and add it again.

The plan isn't posted as a comment. GitHub masks secrets, such as the Cloudflare account and zone IDs and the GCP project ID, in the run log and run summary, but not in comments, so TF-via-PR runs with `comment-pr: never`. The run log and summary are public, as they were before.

#### Who can apply

Only the repository owner can apply, and only to a pull request from a branch of this repository:

- Apply infra only runs for a comment of exactly `/apply` on a pull request whose `author_association` is `OWNER`. Anyone else's comment, and any comment on an issue, skips every job.
- It refuses a pull request from a fork, checked with `gh pr view --json isCrossRepository`, because a comment-triggered run gets the `production` secrets and would check out the fork's code. It also refuses a closed or merged pull request, one behind `main`, and one whose head commit has no pending `terraform/apply`.
- `/apply` runs the pull request head's code, including its Terraform, its scripts and the tool versions in its `mise.toml`, with the `production` secrets. That is why only the owner can trigger it and only on a branch of this repository.
- `issue_comment` runs the workflow file from `main`, never the pull request's copy, so a pull request can't change the Apply infra it triggers. A change to `apply-infra.yml` takes effect once it is merged, so Plan infra doesn't plan every stack for it.
- It refuses a pull request that targets any branch other than `main`.
- Pull requests from forks get no secrets, so Plan infra skips them and they never get `terraform/apply`. To take a fork's change, push it to a branch of this repository and open a pull request from that branch.
- Only workflows with write access can set a commit status, and a fork's pull request run has none, so a fork can't fake `terraform/apply`. Apply infra reads the list of stacks from the plan run that the status links to.

Each plan is encrypted with `TF_PLAN_PASSPHRASE` before upload, because run artifacts of a public repository can be downloaded and a plan holds state and variable values. Only `production-plan` and `production` hold the passphrase.

#### The required check

Under Settings > Rules > Rulesets, edit the ruleset of the default branch. Under Require a pull request before merging, set Required approvals to 0, because Apply infra merges with the workflow's token, which can't approve and isn't a bypass actor, so any required approval makes every merge fail. Under Require status checks to pass, add `terraform/apply` with the source GitHub Actions. A pull request then can't merge until its head commit's plans are applied, or it changes no stack, or its plans show no changes. Apply infra sets the status to success before it merges, so the check passes for its own merge. A push after `/apply` moves the head to a commit without the status, so it needs its plans read and applied again.

## Setup

```
mise install
pre-commit install
```

Every stack keeps its state in the R2 bucket `blacksite-tfstate`, at `<stack path>/terraform.tfstate`, such as `prod/aws/ec2/terraform.tfstate`. Its `backend.tf` uses Terraform's `s3` backend with `use_lockfile`, which locks with a `.tflock` object written only if none exists. The block follows Cloudflare's [Remote R2 backend](https://developers.cloudflare.com/terraform/advanced-topics/remote-backend/) guide, but in place of its `endpoints` and keys it names the AWS profile `r2`, which holds an R2 API token's keys and R2's endpoint. The jobs that run Terraform write that profile from the `R2_STATE_*` secrets with the `r2-profile` action, so neither the account ID nor a key is in git or in a saved plan, and the AWS provider's own login never mixes with the state keys. R2 has no object versioning, so before each apply Apply infra copies the stack's current state to `history/<stack path>/<UTC time>.tfstate` in the same bucket. To restore one, copy it back over the stack's `terraform.tfstate`. To plan from a laptop, add an `r2` profile to `~/.aws/credentials` with the `production` Read & Write token's keys, which `terraform import` and any apply need, or the `production-plan` ones to plan with `-lock=false` only, and to `~/.aws/config` with `endpoint_url = https://<account ID>.r2.cloudflarestorage.com`. Export the provider variables `reusable-terraform.yml` sets for that stack, except the `TENCENTCLOUD_ASSUME_ROLE_*` ones, which only work with a GitHub token. Log in to an AWS, GCP or Tencent stack's cloud with your own AWS credentials, `gcloud auth application-default login`, or a CAM user's `TENCENTCLOUD_SECRET_ID` and `TENCENTCLOUD_SECRET_KEY`. Then write an app stack's `APP_TF_VARS` entry to `secrets.auto.tfvars.json` in its directory, then run `terraform init` and `terraform plan` in the stack directory.

### Grafana Cloud

The collector exports to Grafana Cloud only once all three of these are set, and until then prints to its `debug` exporter.

1. Create a Grafana Cloud stack on the free tier.
2. In the stack's OpenTelemetry (OTLP) connection details, note the OTLP endpoint, such as `https://otlp-gateway-prod-eu-west-2.grafana.net/otlp`, and the instance ID.
3. Create an access policy token with the `metrics:write`, `logs:write` and `traces:write` scopes, and save it as the `GRAFANA_CLOUD_OTLP_TOKEN` secret of the `production` environment.
4. Save the endpoint as the `GRAFANA_CLOUD_OTLP_ENDPOINT` variable and the instance ID as the `GRAFANA_CLOUD_INSTANCE_ID` variable, in the `production` environment, then run Deploy infra.

Terraform creates the alert rules in the stack's Grafana. They need three more values.

5. In the stack's Grafana, under Administration > Users and access > Service accounts, create a service account with the Editor role and one with the Viewer role. Add a token to each. Save the Editor token as the `GRAFANA_AUTH` secret of `production` and the Viewer token as the one of `production-plan`.
6. Save the stack's Grafana URL, such as `https://<stack>.grafana.net`, as the `GRAFANA_URL` repository variable.
7. In the Discord channel that should get the alerts, open Edit Channel > Integrations > Webhooks, create a webhook, and save its URL as the `DISCORD_ALERTS_WEBHOOK_URL` secret of both `production` and `production-plan`.

`shared/grafana` creates one rule group, `blacksite`, that Grafana evaluates every minute against the stack's `grafanacloud-prom` data source. Every firing or resolved alert goes to the Discord channel, grouped by alert name. The six alerts are:

| Alert | Fires when |
| --- | --- |
| VM down | The VM has sent no host metrics for 5 minutes |
| Container down | An app that ran in the last day has had no running container for about 7 minutes, while the VM still sends host metrics |
| Container restarting | An app's containers restarted 3 or more times in 15 minutes, counting Docker's restart policy and autoheal's restarts |
| Container unhealthy | An app's container has been unhealthy for 5 minutes |
| Disk over 85% | A mounted filesystem, other than tmpfs, overlay, squashfs, devtmpfs, nsfs and erofs, is over 85% full |
| Memory over 90% | The VM's memory use has been over 90% for 10 minutes |

An app is `<service>/<role>`, from the Kamal labels on a container, `<service>` when it has a `service` label and no `role`, or the container's name when it has no `service` label. Kamal names its containers with the version, so the container name changes on every deploy and the app doesn't. Docker counts only its restart policy's restarts, so the restarting alert also counts each drop in a container's uptime, which is how an autoheal restart shows. Autoheal restarts a container within seconds of it turning unhealthy, so Container unhealthy fires only for containers without the `autoheal=true` label. Lack of data counts as healthy, so a VM that is down is caught only by the first alert, and an app stays in Container down for a day after you remove it on purpose. Containers labelled `one-off=true`, such as the backup's, and the containers `kamal app exec` starts send no container metrics.

## GitHub repository settings

Plan infra, Apply infra, Deploy infra, Backup and the app deploy workflows read every value below from the repository's Settings > Secrets and variables > Actions, and from the environments that [Create the environments](#create-the-environments) sets up. Secrets never enter git. A missing value doesn't stop a run from starting. The step that needs it fails instead, so check this list when you set up the repo or rotate a credential.

The Cloudflare tunnel token, the Caddy DNS token and the R2 backup keys are not in this list. Terraform creates them in `prod/cloudflare`. Deploy infra reads the Caddy and R2 ones from its outputs, and the tunnel token from the Cloudflare API with the tunnel's ID from its `tunnel_id` output, so a plan needs only Cloudflare Tunnel Read. The app deploy takes each Pages project name from the site's `pages` entry in `app.yml`, so it never reads state.

### Checklist

Every value to set, by where it goes. Required means a run fails without it. Terraform means `prod/apps/renderverse/secrets` writes it on its first apply, so don't set it yourself. The tables after this one say what reads each value and which permissions each credential needs.

Repository variables, under Settings > Secrets and variables > Actions > Variables:

| Name | Needed | How to get it |
| --- | --- | --- |
| `ACTIVE_CLOUD` | Required | `aws`, `gcp`, `contabo` or `tencent`, bootstrap step 4 |
| `GRAFANA_URL` | Required for `shared/grafana` | The Grafana Cloud stack's URL, [Grafana Cloud](#grafana-cloud) step 6 |
| `TAILSCALE_TAILNET` | Required | Tailscale admin console, Settings > General |
| `GCP_PROJECT_ID` | When `ACTIVE_CLOUD` is `gcp` | The GCP project id, bootstrap step 4 |
| `TENCENTCLOUD_OIDC_PROVIDER_ID` | When `ACTIVE_CLOUD` is `tencent` | The CAM identity provider's name, bootstrap step 4 |

Repository secrets:

| Name | Needed | How to get it |
| --- | --- | --- |
| `TAILSCALE_CI_OAUTH_CLIENT_ID`, `TAILSCALE_CI_OAUTH_CLIENT_SECRET` | Required | Tailscale OAuth client with `auth_keys` and `tag:infra-ci`, bootstrap step 7 |
| `GHCR_TOKEN` | For app deploys | Classic personal access token with `read:packages`, from the account that owns the images |

`production` and `production-plan` secrets. Both environments hold the same names: `production` the write credential and `production-plan` the read-only one, except where the row says otherwise.

| Name | Needed | How to get it |
| --- | --- | --- |
| `TF_PLAN_PASSPHRASE` | Required | `openssl rand -base64 32`, the same value in both |
| `R2_STATE_ACCESS_KEY_ID`, `R2_STATE_SECRET_ACCESS_KEY` | Required | R2 API tokens on `blacksite-tfstate`, bootstrap step 1 |
| `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_ZONE_ID` | Required | Cloudflare dashboard, the `kelvinchong.dev` zone overview, the same values in both |
| `CLOUDFLARE_API_TOKEN` | Required | Cloudflare user API tokens, bootstrap step 3 |
| `TAILSCALE_OAUTH_CLIENT_ID`, `TAILSCALE_OAUTH_CLIENT_SECRET` | Required | Tailscale OAuth clients, bootstrap steps 2 and 7 |
| `TERRAFORM_GITHUB_TOKEN` | Required | Fine-grained personal access tokens for this repository, bootstrap step 5 |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | When `ACTIVE_CLOUD` is `gcp` | The workload identity provider's resource name, the same value in both, bootstrap step 4 |
| `AWS_ROLE_ARN` | When `ACTIVE_CLOUD` is `aws` | IAM roles, bootstrap step 4 |
| `TENCENTCLOUD_ROLE_ARN` | When `ACTIVE_CLOUD` is `tencent` | CAM roles, bootstrap step 4 |
| `CNTB_OAUTH2_CLIENT_ID`, `CNTB_OAUTH2_CLIENT_SECRET`, `CNTB_OAUTH2_USER`, `CNTB_OAUTH2_PASS` | When `ACTIVE_CLOUD` is `contabo` | Contabo Customer Control Panel, API, bootstrap step 4 |
| `APP_TF_VARS` | Before the first `bytebase` stack | JSON of each stack's sensitive variables, [add-database](docs/runbooks/add-database.md) step 2, the same value in both |
| `BYTEBASE_POSTGRES_PASSWORD` | Required, `production` only | `openssl rand -hex 32`, bootstrap step 5 |
| `OPS_DATABASE_URL` | Required, `production` only | Supabase, Connect, the session pooler URL of the ops database |
| `GRAFANA_CLOUD_OTLP_TOKEN` | Optional, `production` only | [Grafana Cloud](#grafana-cloud) |
| `GRAFANA_AUTH` | Required for `shared/grafana` | A service account token from the stack's Grafana, one per environment, [Grafana Cloud](#grafana-cloud) step 5 |
| `DISCORD_ALERTS_WEBHOOK_URL` | Required for `shared/grafana` | A Discord channel webhook, the same in both environments, [Grafana Cloud](#grafana-cloud) step 7 |

`production` and `production-plan` variable, before the first `bytebase` stack: `BYTEBASE_WORKLOAD_IDENTITY_EMAIL`, each environment's Bytebase workload identity, bootstrap step 9.

`production` variables, both optional: `GRAFANA_CLOUD_OTLP_ENDPOINT` and `GRAFANA_CLOUD_INSTANCE_ID`, from [Grafana Cloud](#grafana-cloud).

`renderverse-production` secrets:

| Name | Needed | How to get it |
| --- | --- | --- |
| `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_PAGES_TOKEN` | Required | Terraform |
| `OPS_API_AUTH__SECRET_KEY`, `OPS_API_GOOGLE__ENCRYPTION_KEY`, `OPS_API_JSEARCH__ENCRYPTION_KEY` | Required | Terraform |
| `OPS_API_STORAGE__R2__ACCOUNT_ID`, `OPS_API_STORAGE__R2__ACCESS_KEY_ID`, `OPS_API_STORAGE__R2__SECRET_ACCESS_KEY` | Required | Terraform |
| `OPS_API_DATABASE__URL` | Required | The Supabase session pooler URL, with the scheme `postgresql+asyncpg://` |
| `EZCAREER_HARNESS_DATABASE__URL` | Required | The same URL, with the scheme `postgresql+psycopg://` |
| `AIGW_BASE_URL`, `AIGW_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GROQ_API_KEY`, `MISTRAL_API_KEY`, `GOOGLE_API_KEY`, `OPENROUTER_API_KEY` | The ones for the models renderverse's config uses | Each provider's console. `AIGW_BASE_URL` and `AIGW_API_KEY` are the URL and key of the OpenAI-compatible gateway that serves the glm models, and the URL is a secret so the public repo doesn't show it. ezcareer-harness's `config.toml` picks each agent's model and fails to start without a key one of them needs. ezbot's `config.toml` lists its providers, skips one without a key and fails to start without any |
| `OPS_API_AUTH__OIDC__GOOGLE__CLIENT_SECRET`, `OPS_API_AUTH__GITHUB__CLIENT_SECRET`, `OPS_API_GOOGLE__CLIENT_SECRET` | Optional, with the matching client ID in `kamal/renderverse/ops-api/deploy.production.yml` | The Google or GitHub OAuth app |
| `EZBOT_OBSERVABILITY__OTLP_HEADERS` | Optional | The OTLP headers of an external trace backend |

### Variables

| Name | Value | Where it comes from |
| --- | --- | --- |
| `ACTIVE_CLOUD` | `aws`, `gcp`, `contabo` or `tencent` | The cloud the host runs on. Until it is set, Plan infra plans no cloud stack, and Deploy infra and Backup skip |
| `TAILSCALE_TAILNET` | Tailnet ID | Tailscale admin console, Settings > General |
| `GRAFANA_URL` | The Grafana Cloud stack's URL, such as `https://<stack>.grafana.net`, fed to the Grafana provider | [Grafana Cloud](#grafana-cloud) step 6. Set on the repository |
| `GCP_PROJECT_ID` | GCP project id, fed to `TF_VAR_gcp_project_id` | Bootstrap step 4. Only when `ACTIVE_CLOUD` is `gcp` |
| `TENCENTCLOUD_OIDC_PROVIDER_ID` | Name of the CAM OIDC identity provider that trusts GitHub, fed to `TENCENTCLOUD_ASSUME_ROLE_PROVIDER_ID` | Bootstrap step 4. Only when `ACTIVE_CLOUD` is `tencent` |
| `GRAFANA_CLOUD_OTLP_ENDPOINT` | The Grafana Cloud stack's OTLP endpoint, set on the `production` environment | [Grafana Cloud](#grafana-cloud). Empty keeps the collector on its `debug` exporter |
| `GRAFANA_CLOUD_INSTANCE_ID` | The Grafana Cloud stack's instance ID, set on the `production` environment | [Grafana Cloud](#grafana-cloud) |
| `BYTEBASE_WORKLOAD_IDENTITY_EMAIL` | The email of the Bytebase workload identity the environment's jobs log in as, set on `production` and `production-plan`, fed to the Bytebase provider | Bootstrap step 9. While it is unset in the run's environment, preflight skips the database stacks: `plan-all` leaves them out, and a pull request that changes one fails `terraform/apply` |

### Repository secrets

Every job sees these.

| Name | Feeds | Where it comes from |
| --- | --- | --- |
| `TAILSCALE_CI_OAUTH_CLIENT_ID`, `TAILSCALE_CI_OAUTH_CLIENT_SECRET` | `tailscale/github-action` | The `tag:infra-ci` OAuth client, bootstrap step 7 |
| `GHCR_TOKEN` | The app deploy workflows: `KAMAL_REGISTRY_PASSWORD`, the host's registry login before Kamal pulls the app images, and reading the images' commits and the Pages sites with ORAS | A GitHub personal access token with `read:packages`, from the account that owns the packages |

### Environment secrets

A job sees the repository secrets and the secrets of its environment. `production-plan` and `production` hold the same names, so the workflows read each value the same way and the environment decides its scope. `production-plan` holds read-only credentials and `production` the write ones, though a `production-plan` job can still reach the values that [How changes reach production](#how-changes-reach-production) lists. Keep `R2_STATE_ACCESS_KEY_ID` and `R2_STATE_SECRET_ACCESS_KEY` out of the repository secrets, so a job without an environment can't read state.

| Name | Feeds | `production-plan` | `production` | `renderverse-production` |
| --- | --- | --- | --- | --- |
| `R2_STATE_ACCESS_KEY_ID`, `R2_STATE_SECRET_ACCESS_KEY` | The AWS profile `r2` that the `r2-profile` action writes and every stack's backend uses, and Apply infra's copy of the state before each apply | R2 API token with Object Read only on `blacksite-tfstate`: reads state, can't write state or the lock | R2 API token with Object Read & Write on `blacksite-tfstate`, bootstrap step 1 | — |
| `TAILSCALE_OAUTH_CLIENT_ID`, `TAILSCALE_OAUTH_CLIENT_SECRET` | Tailscale provider | OAuth client with `policy_file:read`, `devices:posture_attributes:read`, `devices:core:read`, `dns:read`, `feature_settings:read` and `auth_keys:read` | The Terraform OAuth client, bootstrap steps 2 and 7 | — |
| `CLOUDFLARE_API_TOKEN` | Cloudflare provider, and Deploy infra's read of the tunnel token | Token with User > API Tokens > Read, Account > Cloudflare Pages, Workers R2 Storage and Cloudflare Tunnel > Read, and Zone > Zone, Zone Settings and DNS > Read | The Edit token from bootstrap step 3 | — |
| `CLOUDFLARE_ACCOUNT_ID` | `TF_VAR_account_id`, the state bucket's endpoint in the `r2` profile, `R2_ACCOUNT_ID` for the backup timer, and `wrangler pages deploy` | Same value | Cloudflare dashboard, the `kelvinchong.dev` zone overview | Written by `prod/apps/renderverse/secrets` |
| `CLOUDFLARE_ZONE_ID` | `TF_VAR_zone_id` | Same value | Cloudflare dashboard, the `kelvinchong.dev` zone overview | — |
| `CLOUDFLARE_PAGES_TOKEN` | `wrangler pages deploy`, as `CLOUDFLARE_API_TOKEN` | — | — | A token that can only edit Pages, which `prod/apps/renderverse/secrets` creates and writes |
| `AWS_ROLE_ARN` | `role-to-assume` of `aws-actions/configure-aws-credentials`, the IAM role the job assumes with its GitHub OIDC token, when `ACTIVE_CLOUD` is `aws` | A role with only `AmazonEC2ReadOnlyAccess` that only `production-plan` jobs can assume | A role with `AmazonEC2FullAccess` that only `production` jobs can assume | — |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | `workload_identity_provider` of `google-github-actions/auth`, which logs the job in with its GitHub OIDC token, when `ACTIVE_CLOUD` is `gcp`. A secret so the log masks the project number in it | Same value | Resource name of the `github` provider in the `github` workload identity pool, `projects/<project number>/locations/global/workloadIdentityPools/github/providers/github`, bootstrap step 4 | — |
| `CNTB_OAUTH2_CLIENT_ID`, `CNTB_OAUTH2_CLIENT_SECRET`, `CNTB_OAUTH2_USER`, `CNTB_OAUTH2_PASS` | Contabo provider, when `ACTIVE_CLOUD` is `contabo` | The account's client ID and secret, and the email and API password of a user whose only role grants `READ` on `/v1/compute/instances` and `/v1/firewalls` | The client ID and secret, and an admin user's email and API password, from the Customer Control Panel, API | — |
| `TENCENTCLOUD_ROLE_ARN` | `TENCENTCLOUD_ASSUME_ROLE_ARN`, the CAM role the Tencent Cloud provider assumes with the job's GitHub OIDC token through the identity provider `TENCENTCLOUD_OIDC_PROVIDER_ID` names, when `ACTIVE_CLOUD` is `tencent` | A role whose only policy allows `lighthouse:Describe*` and `tat:Describe*` that only `production-plan` jobs can assume | A role that can manage Lighthouse and TAT that only `production` jobs can assume | — |
| `TERRAFORM_GITHUB_TOKEN` | GitHub provider, as `TF_VAR_github_token`, which writes an app's generated secrets into its GitHub environment | Fine-grained personal access token for this repository only, with Environments > Read-only | Fine-grained personal access token for this repository only, with Environments > Read and write, bootstrap step 5 | — |
| `TF_PLAN_PASSPHRASE` | TF-via-PR's `plan-encrypt`, which encrypts each stored plan before upload and decrypts it before apply | Same value | Generate one, for example with `openssl rand -base64 32` | — |
| `APP_TF_VARS` | Each app stack's sensitive Terraform variables. The plan and apply jobs write the stack's entry to `terraform/<stack>/secrets.auto.tfvars.json`, mode `0600` and git-ignored, and mask its values | Same value | JSON keyed by stack path, such as `{"prod/apps/renderverse/bytebase": {"ops_api_db_username": "…", "ops_api_db_password": "…"}}`. The ops-api user is the Supabase pooler user from [add-database](docs/runbooks/add-database.md). A stack with no entry gets `{}` | — |
| `BYTEBASE_POSTGRES_PASSWORD` | Bytebase's own Postgres, through Ansible | — | Generate one with `openssl rand -hex 32`. Bytebase reads it inside a connection URL, so it may only hold letters, digits, `.`, `_`, `~` and `-` | — |
| `OPS_DATABASE_URL` | The backup timer, through Ansible | — | The full Supabase session pooler connection URL of the ops database | — |
| `GRAFANA_CLOUD_OTLP_TOKEN` | The OpenTelemetry collector's Grafana Cloud export, through Ansible | — | The access policy token from [Grafana Cloud](#grafana-cloud). Empty keeps the collector on its `debug` exporter | — |
| `GRAFANA_AUTH` | Grafana provider | A token of a service account with the Viewer role | A token of a service account with the Editor role, [Grafana Cloud](#grafana-cloud) step 5 | — |
| `DISCORD_ALERTS_WEBHOOK_URL` | `TF_VAR_discord_webhook_url`, the Discord contact point's webhook | Same value | The Discord channel's webhook URL, [Grafana Cloud](#grafana-cloud) step 7 | — |

Only the active cloud's credentials are needed. Add the others when you move the host. AWS, GCP and Tencent hold no keys. Each job logs in with its GitHub OIDC token before Terraform runs, and each provider finds that login itself. AWS uses `aws-actions/configure-aws-credentials`, which exports one-hour credentials for `AWS_ROLE_ARN` as `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`. The state backend ignores them, because it names its own `r2` profile. GCP uses `google-github-actions/auth` with no service account, since the roles are granted to the job's GitHub identity directly. It writes a credentials file that the Google provider finds itself and that fetches a new GitHub token whenever it needs one. Tencent has no official action, so a step fetches the token into `TENCENTCLOUD_ASSUME_ROLE_WEB_IDENTITY_TOKEN`, and the Tencent Cloud provider exchanges it with `TENCENTCLOUD_ASSUME_ROLE_ARN` and `TENCENTCLOUD_ASSUME_ROLE_PROVIDER_ID`. Its session name is `github-actions-<run id>`, so CloudAudit ties each call to its run. The token's subject names the job's environment, and each role trusts only its own environment's subject, so a plan job can't get the write identity. Tencent's token lasts five minutes from the step that fetches it, and its provider exchanges it whenever Terraform starts it, which an apply does twice: for TF-via-PR's parity plan and for the apply. So `terraform init`, the parity plan and any wait for a state lock must fit in those five minutes. A Tencent apply that runs past them fails with an expired token, so comment `/apply` again. CI applies never wait, because they run one at a time and plans don't lock. Bytebase stacks log in the same way: a step fetches a GitHub token with the audience `bytebase` into `BYTEBASE_WORKLOAD_IDENTITY_TOKEN`, and the Bytebase provider exchanges it for a Bytebase token as the workload identity in `BYTEBASE_WORKLOAD_IDENTITY_EMAIL`, which trusts only its own environment's subject. Its token has the same five-minute limit as Tencent's. Contabo has no OIDC login, so it keeps its keys. The bootstrap runbook says how to create each login.

### `renderverse-production` environment secrets

Only Deploy renderverse sees these, on top of the `renderverse-production` column above. Each one is the production value of the setting of that name, which Kamal passes to the containers of each config that lists it under `env.secret`.

`terraform/prod/apps/renderverse/secrets` writes the ones in **bold** and keeps them in its state. It creates ops-api's R2 token, with Object Read & Write on the `portfolio` and `uploads` buckets, and generates `OPS_API_AUTH__SECRET_KEY` as 64 hex characters and the two encryption keys as Fernet keys. Save the others yourself.

| Name | Read by |
| --- | --- |
| `OPS_API_DATABASE__URL`, **`OPS_API_AUTH__SECRET_KEY`**, `OPS_API_AUTH__OIDC__GOOGLE__CLIENT_SECRET`, `OPS_API_AUTH__GITHUB__CLIENT_SECRET`, **`OPS_API_JSEARCH__ENCRYPTION_KEY`**, `OPS_API_GOOGLE__CLIENT_SECRET`, **`OPS_API_GOOGLE__ENCRYPTION_KEY`**, **`OPS_API_STORAGE__R2__ACCESS_KEY_ID`**, **`OPS_API_STORAGE__R2__SECRET_ACCESS_KEY`** | ops-api |
| **`OPS_API_STORAGE__R2__ACCOUNT_ID`** | ops-api, and `artifact-service/deploy.yml`, which builds `ARTIFACT_SERVICE_DOWNLOAD__ALLOWED_HOSTS` from it |
| `EZCAREER_HARNESS_DATABASE__URL`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `AIGW_BASE_URL`, `AIGW_API_KEY` | ezcareer-harness |
| `EZBOT_OBSERVABILITY__OTLP_HEADERS`, `GROQ_API_KEY`, `MISTRAL_API_KEY`, `GOOGLE_API_KEY`, `OPENROUTER_API_KEY` | ezbot |

## Deploy an app

Each app is an inventory group in `ansible/inventories/production/hosts.yml`, whose one host Kamal deploys to, described by data in `group_vars/<app>/`:

- `app.yml` holds `<app>_app`: the app repo, the `files` from it that the deploy copies to the host before Kamal runs, each with its `path` in the repo and its `dest` on the host, the Pages sites, and under `optional_secrets` the names in `kamal/<app>/.kamal/secrets-common` that may be unset. Each entry in `pages` names the site's service, its OCI artifact under `ghcr.io/<owner>`, the directory in it to deploy, and its Pages `project`, the name the app's Cloudflare stack gives the Pages project. An app without a static site leaves `pages` out.
- `caddy.yml` holds `caddy_sites_<app>`, the app's tailnet sites. The `caddy` role serves the sites of every `caddy_sites_*` variable, so a new app adds its routes here without editing a shared file.

`kamal/<app>/<image>/` holds two Kamal configs per image, `deploy.yml` for what every environment shares and `deploy.<environment>.yml` for what differs, as a [Kamal destination](https://kamal-deploy.org/docs/configuration/overview/#destinations). Between them they hold its roles, health checks, memory limits, proxy hosts, the settings that aren't secret under `env.clear`, and the names of its secrets under `env.secret`. `kamal/<app>/.kamal/secrets-common` is committed and holds only references: one `NAME=$NAME` line per secret any config lists under `env.secret`, plus `KAMAL_REGISTRY_PASSWORD=$KAMAL_REGISTRY_PASSWORD`. The values are secrets of the app's GitHub environment, which Kamal reads from the environment variables the deploy exports. [kamal/renderverse/README.md](kamal/renderverse/README.md) describes renderverse's.

The other files in `kamal/<app>/<image>/` are the image's production config files, like a Kubernetes ConfigMap. Right before it deploys an image, Kamal's pre-deploy hook, `kamal/<app>/.kamal/hooks/pre-deploy`, copies them to `/srv/<app>/config/<image>/<revision>/` on the host, and the image's Kamal config mounts the files of `CONFIG_REVISION`, this repo's commit, with `volumes`, read-only, over the paths the image reads them from. Changing one is a pull request and a redeploy of that image, with no image build.

### Host ports

Every app on a host publishes its ports on `127.0.0.1` from the same port space. Kamal publishes no app port: every app's containers sit behind the one kamal-proxy, which publishes `127.0.0.1:8090` (HTTP) and `127.0.0.1:8443`, and routes by Host header. Caddy and cloudflared send an app's public hosts there, and containers reach each other at `http://<image>.internal`. The platform services take 80 and 443 (Caddy), 8080 (Bytebase), and 4317, 4318, 8888 and 13133 (the OpenTelemetry collector).

The collector's ufw rule lets in OTLP from Docker networks in `172.16.0.0/12` only. If Docker allocates an app's network from `192.168.0.0/16`, set `otel_collector_client_networks` with that range added in `group_vars/app_servers/`, such as in an `otel_collector.yml` there.

### Create the environments

Under Settings > Environments, create:

- `production-plan`, with the `production-plan` column's secrets. Leave its deployment branches at No restriction, because Plan infra and preflight read it from pull request runs.
- `production`, with the `production` column's secrets and the two Grafana Cloud variables. Under Deployment branches and tags, pick Selected branches and tags and add the branch rule `main`, so only `main` can apply or read the write credentials. Apply infra runs on `issue_comment`, whose ref is `main`, because GitHub runs that event's workflow from the default branch. Deploy infra and Backup also check for `main` themselves.
- One environment per app and environment, named `<app>-<environment>` after its inventory group and the deploy's `environment` input, such as `renderverse-production`, with its column's secrets and that app's environment secrets. Limit its deployment branches to `main` the same way, so only `main` can deploy the app or read its secrets.

The app deploy job runs in the app's environment, so it sees the repository secrets and that app's, and none of `production`'s or `production-plan`'s. A new secret also goes under `env.secret` in the Kamal config of each image that reads it, and as a line in `kamal/<app>/.kamal/secrets-common`.

renderverse's LLM keys are all optional to the deploy, because renderverse's own config decides which models run. Save the key of each provider its config uses in the `renderverse-production` environment, and `AIGW_BASE_URL` and `AIGW_API_KEY` for the glm models. A service missing a key it needs fails to start, so its deploy fails the health check, and the container's logs say which key is missing.

### Run a deploy

Each app has its own workflow, such as Deploy renderverse (`deploy-renderverse.yml`). Run it from the Actions tab and tick:

- `all`, or each service to deploy. The workflow deploys them one at a time in a fixed order, renderverse's being ezbot-laya, artifact-service, ezcareer-harness, ops-api, ops-web and ezbot, and stops at the first failure. `ops-api` also deploys its worker role. A ticked site, such as `site` for renderverse, deploys that Pages site: the workflow resolves the `main` tag of its artifact, such as `ghcr.io/<owner>/renderverse-spa`, to a digest, pulls it with oras, copies `kamal/<app>/<site>/config.json` into that directory if there is one, runs `wrangler pages deploy` on it, and writes the digest to the run summary. Ticking nothing fails the run.
- `commit`: the full SHA of the app repo to deploy every ticked service at, which each ticked image must have been built at. Empty deploys each image at the commit in the `org.opencontainers.image.revision` label of its `main` tag, the last commit its CI built.

For the services, the workflow joins the tailnet, copies each deployed service's `files` to the host as `deploy` from the commit that service deploys at, installs Kamal 2.12.0, exports as environment variables the secrets that `kamal/<app>/.kamal/secrets-common` names, fails if one that isn't under `optional_secrets` is unset, and for each one copies the config files in its `kamal/<app>/<image>/`, if it has any, and runs `kamal deploy -c <image>/deploy.yml -d <environment> --skip-push --version=<sha>` from `kamal/<app>/`. Kamal pulls `ghcr.io/<owner>/<image>:<sha>`, boots the new container, which runs its migrations first where its config says so, waits for kamal-proxy's health check, then switches traffic and stops the old one. A failed health check leaves the old container serving. Each deployed service and commit goes to the run summary.

A new app adds its own workflow `deploy-<app>.yml`, a copy of `deploy-renderverse.yml` with its services as checkboxes in deploy order, `app: <app>` and `environment: production`, a `kamal/<app>/<image>/deploy.yml` per image with `require_destination: true` and the same `proxy.run` block as every other app on the host, a `deploy.production.yml` beside each, its `kamal/<app>/.kamal/secrets-common`, and a GitHub environment named `<app>-production` with its secrets.

To deploy by hand, or to release a lock a cancelled run left, see [`kamal/renderverse/README.md`](kamal/renderverse/README.md).

### Move from compose to Kamal

Before merging this, merge renderverse's Kamal changes and rebuild every image: the `service` label each image needs (renderverse PR #141) and ops-web's `OPS_API_UPSTREAM` (renderverse PR #142). Then run each `build-*` workflow in renderverse once by hand, so every image's `main` tag carries the label.

Once this change is on `main`, Deploy infra points Caddy and the tunnel at kamal-proxy, so ops and ezbot are down until the first Kamal deploy:

1. Merge, and run Deploy infra. It creates the `deploy` user, autoheal, and the new Caddy and tunnel routes.
2. Over Tailscale SSH as root, run `docker compose -p renderverse stop ops-worker`, so the old worker doesn't run old code against the migrated schema.
3. Run Deploy renderverse with `all` ticked.
4. Run `docker compose -p renderverse down` to remove the compose containers, and delete `/srv/renderverse/.env` and `/srv/renderverse/apps/*/.env`, which hold the old plaintext settings. Kamal's ops-api uses a new `ops-api-data` volume, so `renderverse_ops-api-data` isn't reused. Remove it with `docker volume rm` once nothing in it is needed.

## Runbooks

- [Bootstrap](docs/runbooks/bootstrap.md)
- [Move the host to another cloud](docs/runbooks/move-host.md)
- [Add a database to Bytebase](docs/runbooks/add-database.md)
- [Restore Bytebase from a backup](docs/runbooks/restore-bytebase.md)
