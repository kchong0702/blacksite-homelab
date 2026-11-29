# otel_collector

Runs one OpenTelemetry collector on the host network for every app on the host, and exports traces, metrics and logs to Grafana Cloud. It receives OTLP from the apps, scrapes host metrics from `/` mounted at `/hostfs`, and reads every container's logs from `/var/lib/docker/containers`.

The OTLP receivers bind to `otel_collector_listen_address`, by default the Docker bridge gateway `172.17.0.1`, so they aren't on a public interface. A container reaches them as `host.docker.internal` when its compose service sets `extra_hosts: ["host.docker.internal:host-gateway"]`, for example with `OTLP_ENDPOINT=http://host.docker.internal:4318`. The role opens ports 4317 and 4318 on that address in ufw to `otel_collector_client_networks` only.

If the Grafana Cloud endpoint, instance ID or token is empty, the collector exports only to its `debug` exporter, so a host without Grafana Cloud still runs.

Needs the `base` and `docker` roles first.

It replaces `config.yaml` in `otel_collector_dir` and runs the container as root, so it can read the container logs.

## Variables

Run `ansible-doc -t role -r roles otel_collector` from `ansible/` for the full list, read from `meta/argument_specs.yml`. Set `GRAFANA_CLOUD_OTLP_TOKEN` to export to Grafana Cloud.

## Example

```yaml
- hosts: app_servers
  become: true
  roles:
    - role: otel_collector
      vars:
        otel_collector_grafana_cloud_endpoint: https://otlp-gateway-prod-eu-west-2.grafana.net/otlp
        otel_collector_grafana_cloud_instance_id: "123456"
```

## Behaviour

Idempotent: yes. A change to the config restarts the collector, and each run waits until its health check answers on `127.0.0.1:13133`.
