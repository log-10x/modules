---
icon: simple/beats
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Filebeat and reports on, filters or compacts the events Filebeat hands it. Filebeat then ships the events that come back to their destination, such as Elasticsearch, Logstash, Kafka or S3.

Any stock Filebeat build works, on Linux, macOS or Windows.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Inputs</div><div style='font-size: 10px;'>filestream, container, log</div>"] --> F["<div style='font-size: 14px;'>🧪 script processor</div><div style='font-size: 10px;'>tenx-*.js</div>"]
    F --> B["<div style='font-size: 14px;'>📤 stdout</div><div style='font-size: 10px;'>JSON line per event</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>🔌 unix input</div><div style='font-size: 10px;'>/tmp/tenx_filebeat.sock</div>"]
    C --> D["<div style='font-size: 14px;'>📤 Outputs</div><div style='font-size: 10px;'>ES, Logstash, Kafka, S3</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef socket fill:#0891b2,stroke:#0e7490,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C socket
    class D output
    class E engine
    class F filter
```

</div>

Filebeat's other processors run once, before the event goes to Log10x. Filebeat's own log lines still reach the destinations set in `logging.*`.

## Quickstart

??? tenx-step-config "Step 1: Edit the Filebeat config"

    Load the `unix` input that takes events back, and add the script processor to your inputs. Use any output other than `output.console`; stdout carries the events to Log10x.

    ```yaml title="filebeat.yml"
    # Loads the unix input that receives processed events back from Log10x.
    filebeat.config.inputs:
      enabled: true
      # Linux/macOS
      path: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/conf/tenxNix.yml
      # Windows
      # path: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/conf/tenxWin.yml

    filebeat.inputs:
      - type: filestream
        id: app-logs
        paths:
          - /var/log/app.log

        # An event starts at a line that starts with a date; every other line
        # joins the event before it.
        parsers:
          - multiline:
              type: pattern
              pattern: '^\d{4}-\d{2}-\d{2}'
              negate: true
              match: after

        processors:
          # Hands every event off to Log10x via Filebeat's stdout, then cancels
          # it locally so destinations only see events that came back on the
          # unix socket.
          - script:
              lang: javascript
              file: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/script/tenx-receive.js

    # Use any non-stdout output, output.console would collide with the stdout
    # pipe that carries events to the engine.
    output.elasticsearch:
      hosts: ["https://elasticsearch:9200"]
    ```

??? tenx-run "Step 2: Run Filebeat through Log10x"

    ```bash
    filebeat -c filebeat.yml -e 2>&1 | tenx run @run/input/forwarder/filebeat @apps/receiver groupJoinLines false
    ```

??? tenx-step-deploy "On Kubernetes"

    Use the `log10x-elastic/filebeat` chart, which runs the `log10x/filebeat-10x` image and whose probes check the engine:

    ```bash
    helm repo add log10x-elastic https://log-10x.github.io/elastic-helm-charts
    helm repo update
    helm upgrade --install my-receiver log10x-elastic/filebeat \
      --version 1.5.3 \
      --set tenx.enabled=true \
      --set-file tenx.licenseJwt=license.jwt \
      --namespace logging --create-namespace
    ```

    An existing `elastic/filebeat` release can add Log10x as a values overlay; its probes check Filebeat. The [Helm chart overlay](https://doc.log10x.com/apps/receiver/deploy/#filebeat) shows both paths.

For the read-only Reporter, use `tenx-report.js` in place of `tenx-receive.js` and run `@apps/reporter`, as the [Reporter Quickstart](https://doc.log10x.com/apps/reporter/run/#filebeat) shows.

## What comes back

Each record comes back with the same fields. The mode decides what the message field holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| `receiverOptimize true` | The `message` field holds the compact event, and each new template arrives once as a `tenx-template` event |
| `symbolMessageHashField <name>` | One added field with the pattern hash |

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/stream.yaml) | Stdin input (Filebeat events + Filebeat log lines) and Unix-socket output stream definitions |
    | [`log4j2.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/log4j2.yaml) | Appenders that replay Filebeat's own log lines to the destinations declared in `filebeat.yml`'s `logging.*` |
    | [`script/tenx-receive.js`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/script/tenx-receive.js) | Receiver processor, marks + emits events to stdout, cancels them so they loop back over the socket |
    | [`script/tenx-report.js`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/script/tenx-report.js) | Reporter processor, read-only variant that emits to stdout without canceling |
    | [`conf/tenxNix.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/conf/tenxNix.yml) | `unix` input snippet for Linux/macOS, referenced from your `filebeat.yml` via `filebeat.config.inputs.path`, and read by the engine to discover the socket address |
    | [`conf/tenxWin.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/filebeat/conf/tenxWin.yml) | Same as above for Windows (uses `${TEMP}\tenx_filebeat.sock`) |
