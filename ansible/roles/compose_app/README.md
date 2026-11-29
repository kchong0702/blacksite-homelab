# compose_app

Deploys an app's Docker Compose services by image digest. The role knows no app: each app is data, `<app>_app` in `group_vars/<app>/app.yml` and `<app>_secrets` in `group_vars/<app>/vault.yml`, which the app's own `playbooks/deploy-<app>.yml` passes in.

For each run it:

1. Takes `compose_app_commit`, or finds the latest commit of the app's branch with `git ls-remote`.
2. Checks the repo out at that commit on the controller and copies only the compose files and the other listed files to `compose_app_dir` on the host. It fails if that directory holds a Compose override file, such as `docker-compose.override.yaml`, because those are for local runs.
3. Logs in to the registry, pulls `<registry>/<image>:<compose_app_image_tag>` for each chosen service's image, reads the digest it resolved to, and logs out. Services that share an image are deployed together.
4. Writes each `.env` file in `env_files`, mode `0600`, with the variables from `env` and `compose_app_secrets` whose names start with one of its prefixes. Values are single-quoted, so Compose reads `$` literally, and empty values are left out. The root `.env` also gets one `<IMAGE>_IMAGE=<registry>/<image>@sha256:<digest>` line per image, such as `OPS_API_IMAGE` for `ops-api`. Images of services not chosen keep the digest recorded for them.
5. Fails if another container on the host, such as another app's, already publishes a host port that a chosen service publishes. A published range, such as `8000-8002`, counts each port in it, and a port with no host side counts as none. If this check or `docker compose config` fails, it writes the root `.env` again with the images recorded in `.deployed.json`, which the services still run, and fails before it touches any service.
6. Runs the migrations of the chosen services, then starts the chosen services without their dependencies and waits for them. It enables no Compose profile.
7. Polls each chosen service's `health_url`. If a migration, the start or a health check fails, it puts back the digest each chosen service ran before and starts it again, then fails. Only the images roll back: the files, the other `.env` values and the database stay new.
8. On success, records the image reference of each service in `.deployed.json` in `compose_app_dir`, which the next run reads.

The compose files read each image from its variable, with a local default, for example `image: ${OPS_API_IMAGE:-ops-api:dev}`.

Needs the `docker` role first, and `git` on the controller with read access to the app repo.

## Variables

Run `ansible-doc -t role -r roles compose_app` from `ansible/` for the full list, read from `meta/argument_specs.yml`. Set `REGISTRY_USERNAME` and `REGISTRY_PASSWORD` to pull private images.

## Example

```yaml
- hosts: myapp
  become: true
  roles:
    - role: compose_app
      vars:
        compose_app_name: myapp
        compose_app_secrets:
          API_DATABASE_URL: postgresql://...
        compose_app_definition:
          repo: https://github.com/example/myapp.git
          registry: ghcr.io/example
          compose_files: [compose.yaml]
          services:
            - name: api
              image: myapp-api
              health_url: http://127.0.0.1:8000/health
          migrations:
            - service: api
              command: alembic upgrade head
          env_files:
            - path: .env
              prefixes: [API_]
```

## Behaviour

Idempotent: no. Every run pulls, migrates and checks the chosen services again, so each migration must be safe to rerun, as `alembic upgrade head` is.
