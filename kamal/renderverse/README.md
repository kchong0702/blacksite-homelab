# renderverse on Kamal

One folder per renderverse image, holding its [Kamal 2](https://kamal-deploy.org) config and its production config files. Each deploys `ghcr.io/kchong0702/<image>:<full commit SHA>`, an image the renderverse CI built and labelled `service=<image>`, to the `renderverse` host in `ansible/inventories/<environment>/hosts.yml`. Kamal never builds here: every deploy runs with `--skip-push`.

Each environment is a [Kamal destination](https://kamal-deploy.org/docs/configuration/overview/#destinations). `<image>/deploy.yml` holds what every environment shares and sets `require_destination: true`, so Kamal refuses to run without `-d`. `<image>/deploy.<environment>.yml`, such as `ops-api/deploy.production.yml`, holds what differs: the public hosts, the app's `APP__ENV`, its own URLs and buckets, and the OAuth client IDs. Kamal deep-merges the two, and a list in the destination file, such as `proxy.hosts`, replaces the base one. The destination is also part of every container and proxy service name, such as `ops-api-web-production`. A staging environment adds `deploy.staging.yml` files, its own inventory and its own GitHub environment, and deploys with `-d staging`.

| Image | Roles | Proxy hosts |
| --- | --- | --- |
| `ezbot-laya/` | `web` | `ezbot-laya.internal` |
| `artifact-service/` | `web` | `artifact-service.internal` |
| `ezcareer-harness/` | `web` | `ezcareer-harness.internal` |
| `ops-api/` | `web`, and `worker`, which runs `python -m src.worker` on the same image | `ops-api.internal` |
| `ops-web/` | `web` | `ops-web.internal`, `ops.kelvinchong.dev` |
| `ezbot/` | `web` | `ezbot.internal`, `ezbot.kelvinchong.dev` |

## How traffic flows

Every config shares one kamal-proxy on the host, published on `127.0.0.1:8090` (HTTP) and `127.0.0.1:8443`. Bytebase already holds `127.0.0.1:8080`. kamal-proxy routes each request by its Host header:

- Caddy serves `ops.kelvinchong.dev` on the tailnet and proxies to `127.0.0.1:8090`, keeping the Host header.
- cloudflared sends `ezbot.kelvinchong.dev` to `http://127.0.0.1:8090`, keeping the Host header.
- Containers call each other at `http://<image>.internal`. The proxy's `run` options give the kamal-proxy container a network alias for every `.internal` name on the `kamal` network, so those names resolve to the proxy, which routes them to the live container. A deploy swaps containers behind the proxy without dropping requests.

The `proxy.run` block must be identical in every config, because they all describe the same container. Kamal only applies it when it creates the proxy, so after changing it run `kamal proxy reboot -c ops-api/deploy.yml -d production` once.

## Config

Beside its Kamal configs, an image's folder holds its production config files, like a Kubernetes ConfigMap:

| Image | Files | What they set |
| --- | --- | --- |
| ops-api | `config.toml` | Its settings, for both the `web` and `worker` roles |
| artifact-service | `config.toml` | Its settings |
| ezcareer-harness | `config.toml`, `harness_profiles.yaml` | Each agent's model, the models a user can pick, the agents and workflows it builds, and the harness profiles |
| ezbot | `config.toml` | Its model providers in fallback order, and its settings |

The renderverse site on Pages has a folder too, `renderverse/`, holding only `config.json`: the ezbot API, whether the chatbot is on, the portfolio bucket and `portfolioUserId`, the ops user whose published portfolio it shows. A setting the file leaves out falls back to the value baked into the site's build. The site deploy copies it into the site before `wrangler pages deploy`, and the site fetches `/config.json` when it starts. So a change here is a pull request and a deploy of `site`, with no site build.

Right before it deploys an image, Kamal runs its pre-deploy hook, `.kamal/hooks/pre-deploy`, which copies every file in the image's folder except `deploy*.yml` to `/srv/renderverse/config/<image>/<revision>/` on the host, where the revision is this repo's commit in `CONFIG_REVISION`. `volumes` in `<image>/deploy.yml` mounts each file of that revision read-only over the file the image would read. So a change here is a pull request and a redeploy of that image, with no image build. The hook keeps the ten newest revisions. Kamal runs it on every `kamal deploy`, `kamal redeploy` and `kamal rollback`, from CI or by hand, unless you pass `--skip-hooks`. The app reads environment variables first, so a setting under `env` or in the image, such as the host and port, still wins over the file. The path has no destination in it, so a second destination would need its own folders.

A container keeps its revision's files when it restarts, through autoheal or a reboot, and when a newer deploy fails its health check, as long as the revision is one of the ten newest. `kamal rollback` and a deploy with an older `commit` start a new container, which mounts the revision in `CONFIG_REVISION` at that moment, so they get the current config. To roll back with the config an older container ran, run `docker inspect <container> --format '{{range .Mounts}}{{println .Source}}{{end}}'` on the host and export the commit in the printed `/srv/renderverse/config/<image>/<commit>/` path as `CONFIG_REVISION` first.

These files start as copies of each app's files in renderverse, and production no longer reads renderverse's. The harness's `config.toml` also wires code: `[[agents]]` names each agent's profile, `[[graph_profiles]]` each workflow's, and `harness_profiles` the harness profiles. So when a renderverse commit changes one of these files, such as a new agent, workflow or setting, make the same change here and merge it before deploying that commit. A config that names an agent or setting an image lacks fails that image at startup.

## Secrets

Each config lists the secret names it reads under `env.secret` and keeps every other setting under `env.clear`. Kamal reads the values from `.kamal/secrets-common` in this folder, which is committed and holds only references, in Kamal's form for CI: one `NAME=$NAME` line per secret any config lists under `env.secret`, plus `KAMAL_REGISTRY_PASSWORD`. Kamal fills each from the environment variable of that name when it loads the file. A new secret goes under `env.secret` in the config of each image that reads it, as a line in `.kamal/secrets-common`, and as a secret of each `renderverse-<environment>` GitHub environment. Every environment reads the same secret names, so they sit in `secrets-common`, which Kamal reads for every destination. A secret only one environment reads would go in `.kamal/secrets.<environment>`.

The deploy workflow runs in the `renderverse-<environment>` GitHub environment and, before it runs Kamal, exports as environment variables only the secrets that `.kamal/secrets-common` names. It fails, naming them, if any of those is unset, except the ones under `renderverse_app.optional_secrets` in `ansible/inventories/<environment>/group_vars/renderverse/app.yml`: the client secrets of the OAuth providers that `ops-api/deploy.production.yml` turns off with an empty client ID, `EZBOT_OBSERVABILITY__OTLP_HEADERS`, which the host's collector doesn't need, and every LLM key, because renderverse's config decides which providers each service uses. A service whose config needs a key that is unset fails to start, so its deploy fails the health check. `artifact-service/deploy.yml` builds `ARTIFACT_SERVICE_DOWNLOAD__ALLOWED_HOSTS` from `OPS_API_STORAGE__R2__ACCOUNT_ID` with ERB.

The configs also read `DEPLOY_HOST`, `KAMAL_REGISTRY_USERNAME`, `CONFIG_REVISION` in each one that mounts config files and, in `artifact-service/deploy.yml`, `OPS_API_STORAGE__R2__ACCOUNT_ID` from the environment.

## Migrations

The `web` role of ops-api and ezcareer-harness runs `alembic upgrade head` before it starts the app, in its `cmd`, with the env Kamal wrote for that boot. The old container keeps serving while the new one migrates, and kamal-proxy only switches traffic once the new one passes its health check. Kamal boots ops-api's `worker` after `web` is healthy, so it never starts before the migrations finish. The first deploy on an empty database creates its schema the same way.

Each app's Alembic `env.py` takes a Postgres advisory lock at the start of its migration transaction, so a restart that overlaps a deploy migrates one container at a time. An older image can't upgrade a newer database, so a `kamal rollback` past a migration fails until you downgrade. Downgrade from the running container first, with `kamal app exec -c ops-api/deploy.yml -d production --reuse --roles=web "alembic downgrade <revision>"`, then roll back. Keep each migration working for the previous release (add first, remove in a later release), so a rollback that doesn't cross a migration never needs this.

ops-api and ezcareer-harness allow `deploy_timeout: 180` and a 180-second health start period, since their boot includes the migrations, so autoheal doesn't restart a container mid-migration. Once Kamal can push secrets to a one-off container (basecamp/kamal#1742), the migrations move to a `pre-app-boot` hook running `kamal app exec --push-secrets`, and these `cmd`s go back to the image's own.

## Database connections

ops-api and ezcareer-harness reach Postgres through Supabase's session pooler, which holds a Postgres connection for each open client connection and refuses a client once it has its pool size. The project's pool size is 30. Each engine opens at most its `pool_size` connections, with no overflow:

| Container | Connections |
|---|---|
| ops-api `web` | 5 (`config.toml`) and 1 for `LISTEN` |
| ops-api `worker` | 3 (`OPS_API_DATABASE__POOL_SIZE` in `deploy.yml`) |
| ezcareer-harness | 3 for the engine and 3 for LangGraph's checkpointer (`config.toml`), and 1 for each conversation thread it holds a lock on |

That's 15 and the thread locks while running. A deploy runs a service's old and new containers together, one service at a time, so the most at once is 24 while ops-api deploys. Keep that under 30 when you change a pool size.

## Health

Each role with an HTTP health check sets the same Docker health check the compose files had, a memory limit, and the label `autoheal: "true"`, so the host's autoheal container restarts it when it turns unhealthy. kamal-proxy also checks the `healthcheck` path before it sends traffic to a new container.

## Deploy by hand

Join the tailnet as an admin and run `ssh deploy@blacksite` once, to pass Tailscale's check (Kamal hides its prompt). Export every secret in `.kamal/secrets-common` as an environment variable with the value in the `renderverse-production` environment. GitHub can't show a saved secret, so read the ones `terraform/prod/apps/renderverse/secrets` writes from its state: after the init from the main README's Setup section, run `terraform show -json | jq '[.values.root_module.resources[] | select(.type == "github_actions_environment_secret") | {(.values.secret_name): .values.value}] | add'` in that directory. Then from the repo root:

```
export DEPLOY_HOST=blacksite KAMAL_REGISTRY_USERNAME=<github user> KAMAL_REGISTRY_PASSWORD=<token with read:packages>
export CONFIG_REVISION=$(git rev-parse HEAD)
export OPS_API_DATABASE__URL=<value> OPS_API_STORAGE__R2__ACCOUNT_ID=<value> ...
cd kamal/renderverse
kamal deploy -c ops-api/deploy.yml -d production --skip-push --version=<full commit SHA>
```

A secret left unset reaches the container empty.

Run Kamal from this directory, because the secrets path is relative to it. Kamal needs `CONFIG_REVISION` for every image that mounts config files, which is all but ops-web and ezbot-laya. Any value works for a command that starts no container, such as `kamal lock release` or `kamal proxy reboot`. Commit any change to the image's config files before a deploy, because the hook names the copy after `CONFIG_REVISION` and skips a revision the host already has. Commands that start a container without the hook, such as `kamal app boot` or `kamal app exec` without `--reuse`, need a revision the host already has, so use one a deploy copied. Without the copy, Docker creates the missing path as a root-owned folder, the container fails to start, and the deploy user can't remove that folder, so a later copy of that revision fails until you delete it with `sudo` on the host.

If a run is cancelled or times out mid-deploy, Kamal's deploy lock stays on the host and the next deploy refuses to start. Release it with `kamal lock release -c <image>/deploy.yml -d production`.

artifact-service also needs renderverse's `infra/seccomp/chromium.json` at `/srv/renderverse/seccomp/chromium.json` on the host, which the deploy workflow copies there before it runs Kamal.
