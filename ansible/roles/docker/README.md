# docker

Installs Docker and the compose plugin from Ubuntu's archive (`docker.io`, `docker-compose-v2`), rotates every container's json-file log at `docker_log_max_size`, keeping `docker_log_max_files`, and starts the Docker service. The OpenTelemetry collector tails those files, so the driver stays json-file. Changing those settings restarts Docker, which briefly stops every container on the host, and rotation applies only to containers created after it, so redeploy each app once.

## Variables

Run `ansible-doc -t role -r roles docker` from `ansible/` for the full list, read from `meta/argument_specs.yml`.

## Example

```yaml
- hosts: all
  become: true
  roles:
    - docker
```

## Behaviour

Idempotent: yes.
