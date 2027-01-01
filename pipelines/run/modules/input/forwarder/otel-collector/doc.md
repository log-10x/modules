---
icon: simple/opentelemetry
---

Log10x runs beside the [OpenTelemetry Collector](https://opentelemetry.io/docs/collector/) as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar). The Collector sends it each log over OTLP, and takes it back on a second pipeline for its exporters, such as Elasticsearch, Splunk, S3 or Kafka.

Log10x reports the volume of each message pattern and, with `receiverOptimize true`, replaces each body with a compact event so destinations store less.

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

Enrichment processors run once, in `logs/to-tenx`.

## Quickstart

??? tenx-run "Step 1: Run Log10x"

    Install Log10x ([Linux](https://doc.log10x.com/install/linux/)) and run:

    ```bash
    tenx @run/input/forwarder/otel-collector @apps/receiver groupJoinLines false
    ```

??? tenx-step-config "Step 2: Wire the Collector"

    Use the Collector's core `otelcol` distribution, version 0.151.0 or later. Sending to Splunk needs `otelcol-contrib`, for its `transform` processor and `splunk_hec` exporter.

    The config below is the [sidecar recipe](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml) with a `filelog` receiver. Replace `filelog` with the real receivers and `debug` with the destination exporters.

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

On Kubernetes, the [Helm overlay](https://doc.log10x.com/apps/receiver/deploy/#otel-collector) adds Log10x to the official OpenTelemetry Collector Helm chart.

## Sending to Splunk

The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/), a Splunk app, expands compact events back to their original text in Splunk. Log10x sends each new template once, as a template record.

??? tenx-run "Step 1: Run Log10x"

    Start Log10x with compaction on and the options the Log10x App needs, which its setup page explains:

    ```bash
    tenx @run/input/forwarder/otel-collector @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false
    ```

??? tenx-transform "Step 2: Return pipeline"

    Add a `transform` processor to `logs/from-tenx`, and send the events through the Splunk HEC (HTTP Event Collector) exporter as `tenx_encoded`.

    Set `TENX_NODE_NAME` in the Collector's environment to the name of the machine. In Kubernetes, fill it from the pod's `spec.nodeName`.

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
              # Keep 'tenx_encoded' as the sourcetype; the app looks for it.
              - 'delete_key(attributes, "com.splunk.sourcetype")'
          - context: log
            statements:
              - 'delete_key(attributes, "com.splunk.sourcetype") where attributes["tenx_tag"] == nil'
              # The app uses the time the Collector gave the event.
              - 'set(attributes["tenx_time"], "sender") where attributes["tenx_tag"] == nil'
              # The fields of a field profile become attributes.
              - 'merge_maps(attributes, attributes["fields"], "upsert") where attributes["fields"] != nil'
              - 'delete_key(attributes, "fields")'
              # Splunk source: the log file's path. Splunk host: the machine's name.
              - 'set(attributes["com.splunk.source"], attributes["log.file.path"]) where attributes["tenx_tag"] == nil and attributes["log.file.path"] != nil and attributes["com.splunk.source"] == nil and resource.attributes["com.splunk.source"] == nil'
              - 'set(attributes["host.name"], "${env:TENX_NODE_NAME}") where attributes["tenx_tag"] == nil and attributes["log.file.path"] != nil and attributes["host.name"] == nil and resource.attributes["host.name"] == nil'
              # Template records go to the index tenx_dml.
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

## Delivery

- **Wrong token or index:** the Collector drops the events Splunk refuses for a wrong token or index.
- **Large events:** an event larger than the `max_size` of the queue's batch is dropped with its request.

## What comes back

Attributes, timestamps and the body return to the Collector with the same keys and values. The mode decides what the body holds:

| Mode | The returned record |
|------|---------------------|
| Report or filter | The record as sent |
| Compact (`receiverOptimize true`) | The body holds the compact event. Each new template arrives once as its own record, with `tenx_tag` = `tenx-template` |
| `symbolMessageHashField <name>` | One added attribute with the pattern hash |

Severity and the instrumentation scope come back empty.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/stream.yaml) | OTel Collector OTLP/gRPC input + output stream definitions |
    | [`conf/tenx-sidecar.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml) | Reference Collector config showing the two-pipeline split with no return-path processors |
