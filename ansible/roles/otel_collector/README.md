# otel_collector

Runs one OpenTelemetry collector on the host network for every app on the host, and exports traces, metrics and logs to Grafana Cloud. It receives OTLP from the apps, scrapes host metrics from `/` mounted at `/hostfs`, scrapes every container's Docker stats through the Docker socket at `/var/run/docker.sock`, and reads every container's logs from `/var/lib/docker/containers`.

The OTLP receivers bind to `otel_collector_listen_address`, by default the Docker bridge gateway `172.17.0.1`, so they aren't on a public interface. A container reaches them as `host.docker.internal` when it runs with `--add-host host.docker.internal:host-gateway`, as each Kamal role does through its `add-host` option, at `http://host.docker.internal:4318`. The role opens ports 4317 and 4318 on that address in ufw to `otel_collector_client_networks` only.

The default `otel_collector_client_networks` is `172.16.0.0/12`, which covers Docker's default bridge and compose networks. Docker allocates from `192.168.0.0/16` once that range runs out, or when `default-address-pools` says so. Add that range, or the network's own subnet, to `otel_collector_client_networks`, or ufw drops that network's OTLP.

The Docker stats include the optional `container.restarts`, `container.uptime` and `container.state.health.status` metrics, which the Grafana alert rules read. Grafana Cloud turns resource attributes into `target_info` only, so a `transform/docker` processor copies the container's identity onto each data point. It sets `container_id` and `container_name` to the container's ID and name, so a container recreated under the same name starts new series, and `app` to `<service>/<role>` from the container's Kamal `service` and `role` labels, to `<service>` when it has a `service` label and no `role`, or to the container's name when it has no `service` label. Kamal names its containers with the version, so `app` is what stays the same across deploys. A `filter/one-off` processor drops the metrics of containers labelled `one-off=true` and of the `<service>-<role>-<destination>-exec-<version>-<hex>` containers that `kamal app exec` starts without Kamal's labels, so a finished throwaway container doesn't look like an app that went down. The host metrics include the optional `system.memory.utilization` and `system.filesystem.utilization`.

If the Grafana Cloud endpoint, instance ID or token is empty, the collector exports only to its `debug` exporter, so a host without Grafana Cloud still runs.

Needs the `base` and `docker` roles first.

It replaces `config.yaml` in `otel_collector_dir` and runs the container as root, so it can read the container logs. The Docker socket's `:ro` mount stops nothing: the API still takes writes through it, so the collector has root-level control of the host.

The collector's own container uses Docker's `local` log driver, capped at three 10 MB files, so its log isn't one of the `*-json.log` files its `filelog` receiver reads, and it never reads its own output back in a loop. Read it with `docker logs otel-collector`.

## Variables

Run `ansible-doc -t role -r roles otel_collector` from `ansible/` for the full list, read from `meta/argument_specs.yml`. Set `GRAFANA_CLOUD_OTLP_ENDPOINT`, `GRAFANA_CLOUD_INSTANCE_ID` and `GRAFANA_CLOUD_OTLP_TOKEN` in the environment to export to Grafana Cloud.

## Example

```yaml
- hosts: app_servers
  become: true
  roles:
    - otel_collector
```

## Behaviour

Idempotent: yes. A change to the config restarts the collector in the same run. Each run then waits until a health check answers on `127.0.0.1:13133`, and fails unless the `otel-collector` container is running, and Docker hasn't restarted it since it last started, so another process holding one of the collector's ports fails the play instead of passing on its own health endpoint.
