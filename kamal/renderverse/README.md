# renderverse on Kamal

One [Kamal 2](https://kamal-deploy.org) config per renderverse image. Each deploys `ghcr.io/kchong0702/<image>:<full commit SHA>`, an image the renderverse CI built and labelled `service=<image>`, to the `renderverse` host in `ansible/inventories/prod/hosts.yml`. Kamal never builds here: every deploy runs with `--skip-push`.

| Config | Roles | Proxy hosts |
| --- | --- | --- |
| `ezbot-laya.yml` | `web` | `ezbot-laya.internal` |
| `artifact-service.yml` | `web` | `artifact-service.internal` |
| `ezcareer-harness.yml` | `web` | `ezcareer-harness.internal` |
| `ops-api.yml` | `web`, and `worker`, which runs `python -m src.worker` on the same image | `ops-api.internal` |
| `ops-web.yml` | `web` | `ops-web.internal`, `ops.kelvinchong.dev` |
| `ezbot.yml` | `web` | `ezbot.internal`, `ezbot.kelvinchong.dev` |

## How traffic flows

Every config shares one kamal-proxy on the host, published on `127.0.0.1:8090` (HTTP) and `127.0.0.1:8443`. Bytebase already holds `127.0.0.1:8080`. kamal-proxy routes each request by its Host header:

- Caddy serves `ops.kelvinchong.dev` on the tailnet and proxies to `127.0.0.1:8090`, keeping the Host header.
- cloudflared sends `ezbot.kelvinchong.dev` to `http://127.0.0.1:8090`, keeping the Host header.
- Containers call each other at `http://<image>.internal`. The proxy's `run` options give the kamal-proxy container a network alias for every `.internal` name on the `kamal` network, so those names resolve to the proxy, which routes them to the live container. A deploy swaps containers behind the proxy without dropping requests.

The `proxy.run` block must be identical in every config, because they all describe the same container. Kamal only applies it when it creates the proxy, so after changing it run `kamal proxy reboot -c ops-api.yml` once.

## Secrets

Each config lists the secret names it reads under `env.secret` and keeps every other setting under `env.clear`. Kamal reads the values from `.kamal/secrets` next to the configs, which is git-ignored. `ansible/playbooks/kamal-secrets-renderverse.yml` writes it, mode `0600`, from `renderverse_secrets` in the Ansible Vault, plus `ARTIFACT_SERVICE_DOWNLOAD__ALLOWED_HOSTS`, which it builds from the R2 account ID. Its `KAMAL_REGISTRY_PASSWORD` line points at the variable of that name, so Kamal reads the registry token from the environment when it loads the file.

The configs read `DEPLOY_HOST` and `KAMAL_REGISTRY_USERNAME` from the environment.

## Migrations

The `web` role of ops-api and ezcareer-harness runs `alembic upgrade head` before it starts the app, in its `cmd`, with the env Kamal wrote for that boot. The old container keeps serving while the new one migrates, and kamal-proxy only switches traffic once the new one passes its health check. Kamal boots ops-api's `worker` after `web` is healthy, so it never starts before the migrations finish. The first deploy on an empty database creates its schema the same way.

Each app's Alembic `env.py` takes a Postgres advisory lock, so a restart that overlaps a deploy migrates one container at a time, and an upgrade to head leaves a database already at a newer revision as it is. So a `kamal rollback` past a migration starts the older image on the newer schema, which is why each migration must keep the previous release working: add first, remove in a later release (expand, then contract). To undo a migration itself, downgrade from the running container before rolling back, with `kamal app exec -c ops-api.yml --reuse --roles=web "alembic downgrade <revision>"`.

ops-api and ezcareer-harness allow `deploy_timeout: 180` and a 180-second health start period, since their boot includes the migrations, so autoheal doesn't restart a container mid-migration. Once Kamal can push secrets to a one-off container (basecamp/kamal#1742), the migrations move to a `pre-app-boot` hook running `kamal app exec --push-secrets`, and these `cmd`s go back to the image's own.

## Health

Each role with an HTTP health check sets the same Docker health check the compose files had, a memory limit, and the label `autoheal: "true"`, so the host's autoheal container restarts it when it turns unhealthy. kamal-proxy also checks the `healthcheck` path before it sends traffic to a new container.

## Deploy by hand

Join the tailnet as an admin and run `ssh deploy@blacksite` once, to pass Tailscale's check (Kamal hides its prompt). Then from the repo root:

```
export DEPLOY_HOST=blacksite KAMAL_REGISTRY_USERNAME=<github user> KAMAL_REGISTRY_PASSWORD=<token with read:packages>
(cd ansible && ansible-playbook playbooks/kamal-secrets-renderverse.yml --ask-vault-pass)
cd kamal/renderverse
kamal deploy -c ops-api.yml --skip-push --version=<full commit SHA>
```

Run Kamal from this directory, because the secrets path is relative to it.

If a run is cancelled or times out mid-deploy, Kamal's deploy lock stays on the host and the next deploy refuses to start. Release it with `kamal lock release -c <service>.yml`.

artifact-service also needs renderverse's `infra/seccomp/chromium.json` at `/srv/renderverse/seccomp/chromium.json` on the host, which the deploy workflow copies there before it runs Kamal.
