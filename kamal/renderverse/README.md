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

ops-api and ezcareer-harness run `alembic upgrade head` in their `pre-deploy` hook, in a one-off container of the new version, before Kamal boots it. Each config has its own `hooks_path`, `hooks/<image>`. The one-off container reads the env file Kamal wrote on the host at the last boot, so the first deploy of a service on a host has none and skips its migrations. Deploy the commit the database is already at the first time.

A `kamal rollback` runs the hook too. Pass `--skip-hooks` to roll back past a migration, because the older image doesn't know the newer revision.

## Health

Each role with an HTTP health check sets the same Docker health check the compose files had, a memory limit, and the label `autoheal: "true"`, so the host's autoheal container restarts it when it turns unhealthy. kamal-proxy also checks the `healthcheck` path before it sends traffic to a new container.

## Deploy by hand

Join the tailnet as an admin, then from the repo root:

```
export DEPLOY_HOST=blacksite KAMAL_REGISTRY_USERNAME=<github user> KAMAL_REGISTRY_PASSWORD=<token with read:packages>
(cd ansible && ansible-playbook playbooks/kamal-secrets-renderverse.yml --ask-vault-pass)
cd kamal/renderverse
kamal deploy -c ops-api.yml --skip-push --version=<full commit SHA>
```

Run Kamal from this directory, because the secrets and hooks paths are relative to it.

artifact-service also needs renderverse's `infra/seccomp/chromium.json` at `/srv/renderverse/seccomp/chromium.json` on the host, which the deploy workflow copies there before it runs Kamal.
