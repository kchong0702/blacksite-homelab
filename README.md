# blacksite-homelab

Infrastructure for one tailnet VM that hosts Bytebase and the renderverse backend services, plus the Cloudflare side of kelvinchong.dev. The VM can sit on AWS, GCP, Contabo or Tencent Cloud Lighthouse and moves between them as credits run out.

## The picture

- The renderverse SPA runs on Cloudflare Pages at `kelvinchong.dev` and `www.kelvinchong.dev`.
- ezbot is public through a Cloudflare tunnel at `ezbot.kelvinchong.dev`. cloudflared runs on the host network and sends it to kamal-proxy on `127.0.0.1:8090`, which routes by Host header to the ezbot container.
- ops-web at `ops.kelvinchong.dev` and Bytebase at `bytebase.kelvinchong.dev` are tailnet only. The DNS records are grey-cloud A records that hold the VM's tailnet IP. Caddy on the VM serves them on the tailscale0 address with DNS-01 certificates, and proxies ops-web to kamal-proxy.
- App databases live on Supabase free. Bytebase keeps its own metadata in Postgres on the VM.
- R2 holds the `portfolio` bucket (public at `assets.kelvinchong.dev`), `uploads`, and the private `backups` bucket that receives the daily Postgres dumps.
- One OpenTelemetry collector on the VM serves every app. Containers send OTLP to `http://host.docker.internal:4318`, and it exports their traces, metrics and logs, plus the host's metrics and every container's logs, to Grafana Cloud's free tier.
- Kamal runs the renderverse containers behind one kamal-proxy, and autoheal restarts any of them that turns unhealthy.
- The VM has no inbound public ports. Tailscale SSH is the only way in.

## Who owns what

| Tool | Owns |
| --- | --- |
| Terraform | Anything behind an API: the VM and its tailnet DNS records, the cloud network, Tailscale policy and DNS, Cloudflare Pages and the Pages deploy token every app shares, R2 and the backup token, tunnel, DNS and zone settings, Bytebase instances |
| Ansible | Anything on the VM's disk: packages, firewall, Tailscale join, Docker, the `deploy` user, Caddy, cloudflared, the OpenTelemetry collector, autoheal, Bytebase and the backup timer. It also writes each app's Kamal secrets file in CI |
| Kamal | Each app's containers, from one config per image in `kamal/<app>/`, behind the kamal-proxy they share |
| renderverse CI | Building the app images and the SPA artifact and pushing them to GHCR. The Deploy renderverse workflow here deploys them |

## Layout

```
terraform/
├── modules/                    one module per resource group, no provider config
├── shared/                     stacks with no environment: tailscale, cloudflare (zone settings)
└── prod/                       one stack per HCP workspace
    ├── aws/{network,ec2}/      one folder per cloud, one stack per service
    ├── gcp/{network,gce}/
    ├── tencent/lighthouse/
    ├── contabo/vps/
    ├── cloudflare/             platform: R2, the tunnel, the Caddy DNS and backup tokens
    └── apps/<app>/             each app's own resources: renderverse/{cloudflare,bytebase}
ansible/
├── inventories/<env>/          hosts.yml and group_vars/<group>/; each app is a group with app.yml, vault.yml and caddy.yml
├── roles/                      one role per concern
└── playbooks/                  site.yml with one play per group, backup.yml, kamal-secrets-<app>.yml (one app's Kamal secrets)
kamal/<app>/                    one Kamal config per image, and hooks/<image>/ for each image's hooks
docs/runbooks/                  bootstrap, move-host, add-database, restore-bytebase
```

A staging environment would be a `terraform/staging/` and an `ansible/inventories/staging/` of the same shape.

Only one cloud holds a host at a time. Its compute stack (`prod/aws/ec2`, `prod/gcp/gce`, `prod/tencent/lighthouse` or `prod/contabo/vps`) takes `hosts = { <name> = { size = "small" | "medium", subdomains = [...] } }`. The stack creates the VM, waits for it to join the tailnet, and points `<subdomain>.kelvinchong.dev` at its tailnet IP. It finds the cloud's network by name with that cloud's own provider: the `blacksite` security group in AWS's default VPC, and the `blacksite` subnet in GCP. Contabo has no network, and Tencent's Lighthouse firewall template lives in `prod/tencent/lighthouse` itself, since its provider can't look one up by name.

## How changes reach production

Every apply runs in GitHub Actions. Open a pull request, read the plan in its checks, and merge. Never run `terraform apply` or `ansible-playbook` against production from a laptop, because the next Deploy infra run applies `main` and reverts anything that isn't on it. State commands such as `terraform import` are the exception, and the bootstrap runbook says when to use them.

| Workflow | Runs on | What it does |
| --- | --- | --- |
| Plan infra | Pull requests that touch `terraform/` | `terraform plan` for `shared/tailscale`, `shared/cloudflare`, `prod/cloudflare`, every app's infrastructure stacks and the active cloud's network and compute stacks, and for every app's `bytebase` stack once there is a host and a Bytebase service account. `scripts/workflows/app-stacks.sh` finds the app stacks by folder: each folder under `prod/apps/<app>/` is one, and the `bytebase` ones are the database stacks. Each plan goes to the run summary. Skips pull requests from forks |
| Deploy infra | Merges to `main` that touch `terraform/` or `ansible/`, and manual runs | Applies the same stacks one at a time, in that order, and stops at the first failure. Then runs `site.yml` over Tailscale SSH with the tunnel token, Caddy DNS token and R2 backup keys read from `prod/cloudflare`'s outputs and the Grafana Cloud token, then applies every app's `bytebase` stack. The Ansible and Bytebase steps skip while the active cloud has no host, and the Bytebase step also skips until `BYTEBASE_SERVICE_KEY` is set |
| Backup | Manual runs | Runs `playbooks/backup.yml` and fails if a dump or the upload fails |
| Deploy renderverse | Manual runs | One workflow per app, `deploy-<app>.yml`, with a checkbox per service and site. It calls `reusable-deploy-app.yml`, which deploys the ticked services with Kamal and the ticked Pages sites. See [Deploy an app](#deploy-an-app) |
| Pre-commit, Commit Policy | Every pull request and push | Lint, formatting and commit message checks |

Plan infra and Deploy infra share `reusable-terraform.yml`, which holds the stack credentials and the plan and apply jobs, and `reusable-preflight.yml`, which counts hosts and checks for the Bytebase service account. Deploy infra, Backup and each app's deploy workflow run in the `production` environment, only from `main`, and never at the same time. Every action is pinned to a commit hash, and Dependabot opens a monthly pull request for action and Terraform provider updates.

## Setup

```
mise install
pre-commit install
```

Each Terraform stack runs in the HCP Terraform workspace its `backend.tf` names, in Local execution mode. Each is named after its stack's path, such as `prod-aws-ec2` for `prod/aws/ec2`. To plan from a laptop, export `TF_CLOUD_ORGANIZATION`, `TF_TOKEN_app_terraform_io` and the provider variables the Deploy infra workflow sets for that stack, write an app stack's `APP_TF_VARS` entry to `secrets.auto.tfvars.json` in its directory, then run `terraform init` and `terraform plan` in the stack directory.

### Grafana Cloud

The collector exports to Grafana Cloud only once all three of these are set, and until then prints to its `debug` exporter.

1. Create a Grafana Cloud stack on the free tier.
2. In the stack's OpenTelemetry (OTLP) connection details, note the OTLP endpoint, such as `https://otlp-gateway-prod-eu-west-2.grafana.net/otlp`, and the instance ID.
3. Create an access policy token with the `metrics:write`, `logs:write` and `traces:write` scopes, and save it as the `GRAFANA_CLOUD_OTLP_TOKEN` secret.
4. Save the endpoint as the `GRAFANA_CLOUD_OTLP_ENDPOINT` variable and the instance ID as the `GRAFANA_CLOUD_INSTANCE_ID` variable, in the `production` environment, then run Deploy infra.

## GitHub repository settings

Deploy infra, Backup and the app deploy workflows read every value below from the repository's Settings > Secrets and variables > Actions. Secrets never enter git. A missing value doesn't stop a run from starting. The step that needs it fails instead, so check this list when you set up the repo or rotate a credential.

The Cloudflare tunnel token, the Caddy DNS token and the R2 backup keys are not in this list. Terraform creates them in `prod/cloudflare`, and Deploy infra reads them from its outputs. The app deploy reads each Pages project name from the outputs of the stack that the site's `pages` entry names, such as `prod/apps/renderverse/cloudflare`.

### Variables

| Name | Value | Where it comes from |
| --- | --- | --- |
| `ACTIVE_CLOUD` | `aws`, `gcp`, `contabo` or `tencent` | The cloud the host runs on. Deploy infra and Backup skip until it is set |
| `TF_CLOUD_ORGANIZATION` | HCP Terraform organization name | Bootstrap step 1 |
| `TAILSCALE_TAILNET` | Tailnet name | Tailscale admin console, Settings > General |
| `BYTEBASE_URL` | `https://bytebase.kelvinchong.dev` | Fixed |
| `GCP_PROJECT_ID` | GCP project id, fed to `TF_VAR_project_id` | Bootstrap step 4. Only when `ACTIVE_CLOUD` is `gcp` |
| `GRAFANA_CLOUD_OTLP_ENDPOINT` | The Grafana Cloud stack's OTLP endpoint, set on the `production` environment | [Grafana Cloud](#grafana-cloud). Empty keeps the collector on its `debug` exporter |
| `GRAFANA_CLOUD_INSTANCE_ID` | The Grafana Cloud stack's instance ID, set on the `production` environment | [Grafana Cloud](#grafana-cloud) |

### Secrets

| Name | Feeds | Where it comes from |
| --- | --- | --- |
| `TF_TOKEN_APP_TERRAFORM_IO` | `TF_TOKEN_app_terraform_io` | An HCP Terraform user or team API token, bootstrap step 1 |
| `TAILSCALE_OAUTH_CLIENT_ID`, `TAILSCALE_OAUTH_CLIENT_SECRET` | Tailscale provider | The Terraform OAuth client, bootstrap steps 2 and 7 |
| `TS_OAUTH_CLIENT_ID`, `TS_OAUTH_SECRET` | `tailscale/github-action` | The `tag:infra-ci` OAuth client, bootstrap step 7 |
| `CLOUDFLARE_API_TOKEN` | Cloudflare provider | The token from bootstrap step 3 |
| `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_ZONE_ID` | `TF_VAR_account_id`, `TF_VAR_zone_id`, and `R2_ACCOUNT_ID` for the backup timer | Cloudflare dashboard, the `kelvinchong.dev` zone overview |
| `BYTEBASE_POSTGRES_PASSWORD` | Bytebase's own Postgres, through Ansible | Generate one, for example with `openssl rand -base64 32` |
| `OPS_DATABASE_URL` | The backup timer, through Ansible | The full Supabase session pooler connection URL of the ops database |
| `GRAFANA_CLOUD_OTLP_TOKEN` | The OpenTelemetry collector's Grafana Cloud export, through Ansible | The access policy token from [Grafana Cloud](#grafana-cloud). Empty keeps the collector on its `debug` exporter |
| `BYTEBASE_SERVICE_ACCOUNT`, `BYTEBASE_SERVICE_KEY` | Bytebase provider | The service account from bootstrap step 9 |
| `APP_TF_VARS` | Each app stack's sensitive Terraform variables. Plan infra and Deploy infra write the stack's entry to `terraform/<stack>/secrets.auto.tfvars.json`, mode `0600` and git-ignored, and mask its values | JSON keyed by stack path, such as `{"prod/apps/renderverse/bytebase": {"ops_api_db_username": "…", "ops_api_db_password": "…"}}`. The ops-api user is the Supabase pooler user from [add-database](docs/runbooks/add-database.md). A stack with no entry gets `{}` |
| `ANSIBLE_VAULT_PASSWORD` | The app deploy workflows only: the playbook that writes an app's Kamal secrets | The password you encrypt each vault value with, see [Create an app's vault](#create-an-apps-vault) |
| `GHCR_TOKEN` | The app deploy workflows: `KAMAL_REGISTRY_PASSWORD`, the host's registry login before Kamal pulls the app images, and reading the images' commits and the Pages sites with ORAS | A GitHub personal access token with `read:packages`, from the account that owns the packages |
| `DEPLOY_SSH_KEY` | The app deploy workflows: the private key Kamal and the file copy SSH in to the host with, as `deploy` | Generate a pair with `ssh-keygen -t ed25519 -C deploy -N '' -f deploy`, save `deploy` here and the contents of `deploy.pub` as `app_host_authorized_key` in `ansible/inventories/prod/group_vars/app_servers/app_host.yml`. Tailscale SSH on the host admits CI by the `tag:infra-ci` rule in the tailnet policy, so the key only counts if the host runs plain sshd instead |
| `CLOUDFLARE_PAGES_TOKEN` | The app deploy workflows: `wrangler pages deploy` | The `pages_deploy_token` output of `prod/cloudflare`, bootstrap step 7. It can deploy any Pages project in the account, so every app's sites share it |

Only the active cloud's credentials are needed. Add the others when you move the host.

| `ACTIVE_CLOUD` | Secrets | Where they come from |
| --- | --- | --- |
| `aws` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | An IAM user's access key |
| `gcp` | `GOOGLE_CREDENTIALS` | A service account JSON key in the project |
| `contabo` | `CNTB_OAUTH2_CLIENT_ID`, `CNTB_OAUTH2_CLIENT_SECRET`, `CNTB_OAUTH2_USER`, `CNTB_OAUTH2_PASS` | Contabo Customer Control Panel, API |
| `tencent` | `TENCENTCLOUD_SECRET_ID`, `TENCENTCLOUD_SECRET_KEY` | Tencent Cloud CAM, API keys |

## Deploy an app

Each app is an inventory group in `ansible/inventories/prod/hosts.yml`, whose one host Kamal deploys to, described by data in `group_vars/<app>/`:

- `app.yml` holds `<app>_app`: the app repo, the `files` from it that the deploy copies to the host before Kamal runs, each with its `path` in the repo and its `dest` on the host, and the Pages sites. Each entry in `pages` names the site's service, its OCI artifact under `ghcr.io/<owner>`, the directory in it to deploy, and the Terraform stack and output that hold its Pages project name. An app without a static site leaves `pages` out.
- `vault.yml` holds `<app>_secrets`, each value encrypted on its own with Ansible Vault. `vault.yml.example` lists its keys.
- `caddy.yml` holds `caddy_sites_<app>`, the app's tailnet sites. The `caddy` role serves the sites of every `caddy_sites_*` variable, so a new app adds its routes here without editing a shared file.

`kamal/<app>/` holds one Kamal config per image: its roles, health checks, memory limits, proxy hosts, the settings that aren't secret under `env.clear`, and the names of its secrets under `env.secret`. [kamal/renderverse/README.md](kamal/renderverse/README.md) describes renderverse's. `playbooks/kamal-secrets-<app>.yml` writes the secrets file Kamal reads, `kamal/<app>/.kamal/secrets`, from the vault.

### Host ports

Every app on a host publishes its ports on `127.0.0.1` from the same port space. Kamal publishes no app port: every app's containers sit behind the one kamal-proxy, which publishes `127.0.0.1:8090` (HTTP) and `127.0.0.1:8443`, and routes by Host header. Caddy and cloudflared send an app's public hosts there, and containers reach each other at `http://<image>.internal`. The platform services take 80 and 443 (Caddy), 8080 (Bytebase), and 4317, 4318, 8888 and 13133 (the OpenTelemetry collector).

The collector's ufw rule lets in OTLP from Docker networks in `172.16.0.0/12` only. If Docker allocates an app's network from `192.168.0.0/16`, set `otel_collector_client_networks` with that range added in `group_vars/app_servers/`, such as in an `otel_collector.yml` there.

### Create an app's vault

Each secret is encrypted on its own, inline, rather than the whole file. Ansible decrypts a value only when a task uses it, so only the app deploy workflows need the vault password, and Deploy infra and Backup run on the same host without it. A diff also shows which secret changed.

Copy `vault.yml.example` to `vault.yml`, then encrypt each value from `ansible/` with one password, and save that password as the `ANSIBLE_VAULT_PASSWORD` secret:

```
ansible-vault encrypt_string --ask-vault-pass --stdin-name OPS_API_DATABASE__URL
```

Type the value, press Ctrl-D, and paste the `OPS_API_DATABASE__URL: !vault |` block it prints over that key, indented under `renderverse_secrets`. Change a value the same way. The pre-commit hook refuses a `vault.yml` with any value that isn't encrypted. A new secret also goes under `env.secret` in the Kamal config of each image that reads it.

renderverse also needs `AIGW_BASE_URL` set in `kamal/renderverse/ezcareer-harness.yml`, the OpenAI-compatible gateway that serves the glm models, with `AIGW_API_KEY` in the vault. ezcareer-harness builds every agent at startup and fails without them.

### Run a deploy

Each app has its own workflow, such as Deploy renderverse (`deploy-renderverse.yml`). Run it from the Actions tab and tick:

- `all`, or each service to deploy. The workflow deploys them one at a time in a fixed order, renderverse's being ezbot-laya, artifact-service, ezcareer-harness, ops-api, ops-web and ezbot, and stops at the first failure. `ops-api` also deploys its worker role. A ticked site, such as `site` for renderverse, deploys that Pages site: the workflow resolves the `main` tag of its artifact, such as `ghcr.io/<owner>/renderverse-spa`, to a digest, pulls it with oras, runs `wrangler pages deploy` on its directory, and writes the digest to the run summary. Ticking nothing fails the run.
- `commit`: the full SHA of the app repo to deploy every ticked service at, which each ticked image must have been built at. Empty deploys each image at the commit in the `org.opencontainers.image.revision` label of its `main` tag, the last commit its CI built.

For the services, the workflow joins the tailnet, copies the app's `files` to the host as `deploy` at `commit`, or the latest `main`, writes the Kamal secrets, installs Kamal 2.12.0, and runs `kamal deploy -c <image>.yml --skip-push --version=<sha>` from `kamal/<app>/` for each one. Kamal pulls `ghcr.io/<owner>/<image>:<sha>`, runs the image's `pre-deploy` hook, such as renderverse's migrations, boots the new container, waits for kamal-proxy's health check, then switches traffic and stops the old one. A failed health check leaves the old container serving. Each deployed service and commit goes to the run summary.

A new app adds its own workflow `deploy-<app>.yml`, a copy of `deploy-renderverse.yml` with its services as checkboxes in deploy order and `app: <app>`, its Kamal configs in `kamal/<app>/` with the same `proxy.run` block as every other app on the host, and its own `playbooks/kamal-secrets-<app>.yml`.

To deploy by hand instead, join the tailnet as an admin and run this from the repo root, with a GitHub token that can read the packages:

```
export DEPLOY_HOST=blacksite KAMAL_REGISTRY_USERNAME=<github user> KAMAL_REGISTRY_PASSWORD=<token with read:packages>
(cd ansible && ansible-playbook playbooks/kamal-secrets-renderverse.yml --ask-vault-pass)
cd kamal/renderverse
kamal deploy -c ops-api.yml --skip-push --version=<full commit SHA>
```

### Move from compose to Kamal

The compose stack that `compose_app` ran in `/srv/renderverse` still holds the old containers until you remove it. Once this change is on `main`, Deploy infra points Caddy and the tunnel at kamal-proxy, so ops and ezbot are down until the first Kamal deploy:

1. Add the deploy key as `DEPLOY_SSH_KEY` and `app_host_authorized_key`, and merge. Deploy infra creates the key, autoheal, and the new Caddy and tunnel routes.
2. Run Deploy renderverse with `all` ticked. Each image needs the `service` label, so its `main` tag must come from a renderverse build that sets it.
3. Over Tailscale SSH as root, run `docker compose -p renderverse down` to stop the compose containers. Their named volumes stay until you remove them with `docker volume rm`.

## Runbooks

- [Bootstrap](docs/runbooks/bootstrap.md)
- [Move the host to another cloud](docs/runbooks/move-host.md)
- [Add a database to Bytebase](docs/runbooks/add-database.md)
- [Restore Bytebase from a backup](docs/runbooks/restore-bytebase.md)
