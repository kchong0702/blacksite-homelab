# autoheal

Runs [willfarrell/autoheal](https://github.com/willfarrell/docker-autoheal) with the Docker socket mounted. It restarts any container that Docker reports `unhealthy` and that has the label `autoheal=true`, so a container whose health check keeps failing gets a restart instead of staying up and broken. A container without a Docker health check is never unhealthy, so the label does nothing on it.

Every app on the host opts in through its own labels. renderverse's Kamal configs set `autoheal: "true"` on each role that has a health check.

Needs the `docker` role first.

## Variables

Run `ansible-doc -t role -r roles autoheal` from `ansible/` for the full list, read from `meta/argument_specs.yml`.

## Example

```yaml
- hosts: app_servers
  become: true
  roles:
    - autoheal
```

## Behaviour

Idempotent: yes. Changing `autoheal_version` or the label recreates the container.
