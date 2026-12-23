---
icon: simple/opentelemetry
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) to the [OpenTelemetry Collector](https://opentelemetry.io/docs/collector/), which sends its logs to Log10x and takes them back on a second pipeline before its destination exporters. Log10x counts each message pattern for metrics and, with `receiverOptimize true`, also replaces each body with a compact event so destinations store less.

In the default mode, each record's attributes, timestamp and body return unchanged. Kubernetes metadata such as `k8s.pod.name`, `k8s.namespace.name`, `k8s.container.name` and labels reaches destinations such as Elasticsearch, Splunk, S3 and Kafka as it left. A compact event holds the event's values plus the id of its template.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Receivers</div><div style='font-size: 10px;'>filelog, otlp, journald</div>"] --> F["<div style='font-size: 14px;'>🧪 logs/to-tenx</div><div style='font-size: 10px;'>k8sattributes, resource, transform</div>"]
    F --> B["<div style='font-size: 14px;'>📤 otlp exporter</div><div style='font-size: 10px;'>OTLP/gRPC → :4317</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ Log10x</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 otlp receiver</div><div style='font-size: 10px;'>:24225 (no enrichment)</div>"]
    C --> D["<div style='font-size: 14px;'>📤 Destinations</div><div style='font-size: 10px;'>ES, Splunk, S3, Kafka</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C filter
    class D output
    class E engine
    class F filter
```

</div>

### Data Flow

- 📂 **Receivers**: the existing OTel receivers, such as `filelog`, `otlp`, `journald` and `kafka`, feed events into the `logs/to-tenx` pipeline.
- 🧪 **`logs/to-tenx`**: the enrichment processors, such as `k8sattributes`, `resource`, `attributes`, `transform` and `filter`, run here exactly once, before the Collector sends the event to Log10x. They belong to this pipeline only, so none of them runs on the return path.
- 📤 **OTLP exporter**: the Collector forwards the enriched event to the Log10x sidecar over OTLP/gRPC on TCP `:4317`. The request carries resource attributes, scope info, log-record attributes and the body.
- ⚡ **Log10x**: the Log10x Receiver app filters events by rate and policy and can compact them to reduce volume.
- 📥 **`logs/from-tenx`**: processed events come back to the Collector's OTLP/gRPC receiver on `:24225`. A Splunk destination adds one processor of its own here, shown under [Splunk](#sending-to-splunk).
- 📤 **Destinations**: the OTel destination exporters, such as `elasticsearch`, `splunkhec`, `kafka` and `awss3`, read the return pipeline and send the events on.

### Transport

=== "Kubernetes"

    The Helm chart connects the two containers over unix domain sockets on a shared `/tmp` emptyDir. The Collector sends events to Log10x via syslog on `/tmp/tenx-otel-in.sock` and receives processed events back via fluentforward on `/tmp/tenx-otel-out.sock`. The [Helm overlay](https://doc.log10x.com/apps/receiver/deploy/#otel-collector) deploys this on the official OpenTelemetry Collector Helm chart.

=== "Host"

    The Collector sends events via its native [OTLP/gRPC exporter](https://github.com/open-telemetry/opentelemetry-collector/tree/main/exporter/otlpexporter) and receives them back via its OTLP/gRPC receiver. The diagram above and the Quickstart below show this VM/CLI recipe.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    Install Log10x ([Linux](https://doc.log10x.com/install/linux/)) and run:

    ```bash
    tenx @run/input/forwarder/otel-collector @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Wire the Collector"

    The config below is the [sidecar recipe](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml) with a `filelog` receiver. Replace `filelog` with the real receivers and `debug` with the destination exporters.

    `logs/to-tenx` runs from the receivers through enrichment to the `otlp/tenx` exporter. `logs/from-tenx` takes the returning events straight to the destination exporters.

    The OTLP receiver and exporter ship in the core `otelcol` distribution, and this config runs on version 0.151.0 and later. Sending to Splunk also needs the `transform` processor and the `splunk_hec` exporter from `otelcol-contrib`.

    ```yaml title="otelcol.yaml"
    receivers:
      filelog:
        include: [/var/log/app.log]
        # An event starts at a line that starts with a date; every other line
        # joins the event before it.
        multiline:
          line_start_pattern: '^\d{4}-\d{2}-\d{2}'

      # Receive processed events back from Log10x over OTLP/gRPC
      otlp/tenx:
        protocols:
          grpc:
            endpoint: 0.0.0.0:24225

    exporters:
      # Hand off to the Log10x sidecar over OTLP/gRPC
      otlp/tenx:
        endpoint: 127.0.0.1:4317
        tls:
          insecure: true
        # Log10x answers a request once its records are written back, which can
        # take several seconds; a shorter timeout sends the request again.
        timeout: 30s
        # A refused or failed request is sent again, without a deadline.
        retry_on_failure:
          enabled: true
          max_elapsed_time: 0
        sending_queue:
          enabled: true
          # One sender keeps records in the order they were read; the engine
          # groups multi-line events from consecutive records.
          num_consumers: 1
          # A full queue holds the receivers back instead of dropping records.
          block_on_overflow: true
          # Requests of at most 2 MiB, well under the largest Log10x takes
          # (otelCollectorInputMaxMessageSize); a backlog read at once is split.
          batch:
            flush_timeout: 1s
            sizer: bytes
            min_size: 1048576
            max_size: 2097152

      debug:
        verbosity: detailed

    service:
      pipelines:
        logs/to-tenx:
          receivers: [filelog]
          exporters: [otlp/tenx]
        logs/from-tenx:
          receivers: [otlp/tenx]
          exporters: [debug]
    ```

## Sending to Splunk

The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/), a Splunk app, expands compact events back to their original text in Splunk. Log10x sends each new template once, as a template record.

??? tenx-run "Step 1: Run Log10x"

    Start Log10x with compaction on and the options the Log10x App needs, which its setup page explains:

    ```bash
    tenx @run/input/forwarder/otel-collector @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false
    ```

??? tenx-transform "Step 2: Return pipeline"

    One `transform` processor on `logs/from-tenx` prepares the events for the app, and the Splunk HEC (HTTP Event Collector) exporter sends the compact events as `tenx_encoded`. The processor:

    - Sends each template record to the app's `tenx_dml` index as the sourcetype `tenx_dml_raw_json`, with the template as its event.
    - Sets the indexed field `tenx_time=sender` on every other event. With it, the app uses the time the Collector gave the event in place of a timestamp in the event's text.
    - Removes `com.splunk.sourcetype` from each resource and from every other event. The Splunk HEC exporter would otherwise use it in place of `tenx_encoded`, the sourcetype the app looks for.
    - Merges a field profile's `fields` map into the event's attributes. A field profile is the list of fields a source's Splunk add-on reads.
    - Sets the event's Splunk source to the path of its log file, and its Splunk host to the value of `TENX_NODE_NAME`. A source or host the event already carries is kept.

    The `filelog` receiver records the path only with `include_file_path: true`. Set `TENX_NODE_NAME` in the Collector's environment to the name of the machine; in Kubernetes, fill it from the pod's `spec.nodeName`.

    ```yaml title="otelcol.yaml"
    receivers:
      filelog:
        include_file_path: true

    processors:
      transform/splunk:
        error_mode: ignore
        log_statements:
          - context: resource
            statements:
              - 'delete_key(attributes, "com.splunk.sourcetype")'
          - context: log
            statements:
              - 'delete_key(attributes, "com.splunk.sourcetype") where attributes["tenx_tag"] == nil'
              - 'set(attributes["tenx_time"], "sender") where attributes["tenx_tag"] == nil'
              - 'merge_maps(attributes, attributes["fields"], "upsert") where attributes["fields"] != nil'
              - 'delete_key(attributes, "fields")'
              - 'set(attributes["com.splunk.source"], attributes["log.file.path"]) where attributes["tenx_tag"] == nil and attributes["log.file.path"] != nil and attributes["com.splunk.source"] == nil and resource.attributes["com.splunk.source"] == nil'
              - 'set(attributes["host.name"], "${env:TENX_NODE_NAME}") where attributes["tenx_tag"] == nil and attributes["log.file.path"] != nil and attributes["host.name"] == nil and resource.attributes["host.name"] == nil'
              - 'set(body, {"templateHash": attributes["templateHash"], "template": attributes["template"]}) where attributes["tenx_tag"] == "tenx-template"'
              - 'set(body["templateEncoding"], attributes["templateEncoding"]) where attributes["tenx_tag"] == "tenx-template" and attributes["templateEncoding"] != nil'
              - 'set(body["timestampFormat"], attributes["timestampFormat"]) where attributes["tenx_tag"] == "tenx-template" and attributes["timestampFormat"] != nil'
              - 'set(body["timestampZone"], attributes["timestampZone"]) where attributes["tenx_tag"] == "tenx-template" and attributes["timestampZone"] != nil'
              - 'set(attributes["com.splunk.index"], "tenx_dml") where attributes["tenx_tag"] == "tenx-template"'
              - 'set(attributes["com.splunk.sourcetype"], "tenx_dml_raw_json") where attributes["tenx_tag"] == "tenx-template"'
              - 'keep_keys(attributes, ["com.splunk.index", "com.splunk.sourcetype"]) where attributes["com.splunk.sourcetype"] == "tenx_dml_raw_json"'

    exporters:
      splunk_hec:
        token: "${env:SPLUNK_HEC_TOKEN}"
        endpoint: "https://splunk.example.com:8088/services/collector"
        sourcetype: tenx_encoded
        index: app_logs

    service:
      pipelines:
        logs/from-tenx:
          receivers: [otlp/tenx]
          processors: [transform/splunk]
          exporters: [splunk_hec]
    ```

??? tenx-step-deploy "Step 3: Set up Splunk"

    Allow the `tenx_dml` index and the index of the compact events on the HEC token, then set up the Log10x App as its [setup page](https://doc.log10x.com/apps/receiver/compact/splunk/) shows.

## Round Trip

Resource attributes, log-record attributes, timestamps and the body return to the Collector with the same keys and values, each in its place. `LogRecord.body` keeps the message in its original `AnyValue` shape, so a `body.stringValue` returns byte-for-byte unchanged. Severity and the instrumentation scope come back empty.

The [OTLP output](https://doc.log10x.com/run/output/event/otlp/) writes the fields that arrived under `Resource` back under `Resource`, the configured body field to `LogRecord.body`, and every other field as a log-record attribute. Records that share resource attributes go out under one `ResourceLogs` entry per export. An exporter that maps resource attributes to its own fields does so as it would on the original record.

### By Mode

What else changes between in and out depends on the Receiver app mode:

| Mode | Difference vs the event the Collector sent in |
|------|------------------------------------------------|
| Receive (default) | The same attributes with the same keys and values. Every attribute returns where it arrived, as described above. |
| Receive + `symbolMessageHashField <name>` | As above, plus one new field named `<name>` carrying the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The body, or the field named by `otelCollectorInputMessageField`, holds the compact event in place of the original text. Each new template arrives once as its own log record, with no body and `tenx_tag` = `tenx-template`. All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

A template record carries `templateHash` and `template`, plus `templateEncoding`, `timestampFormat` and `timestampZone` when the template has them. Route on `tenx_tag` to send template records to their own destination.

`symbolMessageHashField` is unset by default, so each record returns with its own fields only. The engine still computes the pattern hash as `tenx_hash` for metrics and aggregation, and keeps it inside the engine.

To add the hash to each record, name a field in `symbolMessageHashField`, either as a launch argument (`tenx @run/input/forwarder/otel-collector @apps/receiver symbolMessageHashField my_custom_hash`) or as an environment variable of the same name.

### Input Fields

Log10x reads the log line text from the JSON field named by `otelCollectorInputMessageField` (default `body`). The event's source is a `tag` field the input sets from `service.name`, falling back to `k8s.pod.name` and then to the literal `"otel"`.

All other resource and log-record attributes, such as `k8s.pod.name`, `k8s.namespace.name` and `service.name`, arrive as flat top-level fields on the record. The [k8s initializer](https://doc.log10x.com/run/initialize/k8s/) reads the container, pod and namespace names from the `k8s.*` attributes, so per-container rate caps and k8s metric labels need no extra Collector processor.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/stream.yaml) | OTel Collector OTLP/gRPC input + output stream definitions |
    | [`conf/tenx-sidecar.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml) | Reference Collector config showing the two-pipeline split with no return-path processors |

Cribl Stream and Cribl Edge use this input too, as the [Cribl](https://doc.log10x.com/run/input/forwarder/cribl/) page shows.
