# app_host

Creates the `deploy` user that Kamal deploys the app containers as, adds it to the `docker` group, and writes `app_host_authorized_key` as its only authorized SSH key. It also creates the directory, owned by that user, that holds the files the app's containers mount, such as renderverse's seccomp profile. The app deploy workflows copy those files and run Kamal. This role never runs the app containers.

Needs the `docker` role first, for the `docker` group.

## Variables

Run `ansible-doc -t role -r roles app_host` from `ansible/` for the full list, read from `meta/argument_specs.yml`.

## Example

```yaml
- hosts: app_servers
  become: true
  roles:
    - role: app_host
      vars:
        app_host_authorized_key: ssh-ed25519 AAAA... deploy
```

## Behaviour

Idempotent: yes. An empty `app_host_authorized_key` leaves the user's `authorized_keys` as it is.
