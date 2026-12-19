---
icon: simple/opentelemetry
---

Runs 10x Engine as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) to the [OpenTelemetry Collector](https://opentelemetry.io/docs/collector/) for reporting, receiving, and optimizing events before they ship to their destination (Elasticsearch, Splunk, S3, Kafka, …). The Collector and Log10x run as peer processes. On Kubernetes, the Helm chart connects the two containers over unix domain sockets on a shared `/tmp` emptyDir: the Collector sends events to Log10x via syslog on `/tmp/tenx-otel-in.sock` and receives processed events back via fluentforward on `/tmp/tenx-otel-out.sock`. The Architecture and Quickstart below show the VM/CLI recipe instead, where the Collector sends events via its native [OTLP/gRPC exporter](https://github.com/open-telemetry/opentelemetry-collector/tree/main/exporter/otlpexporter) and receives them back via its OTLP/gRPC receiver. Resource attributes, log-record attributes, timestamps and body survive the round trip, so k8s metadata (`k8s.pod.name`, `k8s.namespace.name`, `k8s.container.name`, labels, …) reaches your destinations with its name and value unchanged. Each attribute also keeps its place: a resource attribute returns under `Resource` and a log-record attribute on the log record. See [What an event looks like on the way back](#what-an-event-looks-like-on-the-way-back).

!!! note "Distribution"

    Both the OTLP receiver and OTLP exporter ship in the core `otelcol` distribution, no `otelcol-contrib` build is required. Tested against `otelcol` v0.151.0+.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Receivers</div><div style='font-size: 10px;'>filelog, otlp, journald</div>"] --> F["<div style='font-size: 14px;'>🧪 logs/to-tenx</div><div style='font-size: 10px;'>k8sattributes, resource, transform</div>"]
    F --> B["<div style='font-size: 14px;'>📤 otlp exporter</div><div style='font-size: 10px;'>OTLP/gRPC → :4317</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Receive/Optimize</div>"]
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

- 📂 **Receivers**, Your existing OTel receivers (`filelog`, `otlp`, `journald`, `kafka`, …) feed events into the `logs/to-tenx` pipeline.
- 🧪 **`logs/to-tenx`**, Your enrichment processors (`k8sattributes`, `resource`, `attributes`, `transform`, `filter`, …) run here exactly once before the event is handed off to Log10x. The processors live on this pipeline only; the return-path pipeline never sees them.
- 📤 **OTLP exporter** → Log10x, The Collector forwards the enriched event to the Log10x sidecar over OTLP/gRPC on TCP `:4317`. Resource attributes, scope info, log-record attributes, and the body all travel on the wire.
- ⚡ **10x Engine**, The Receiver app applies rate/policy-based filtering and optionally compacts events for volume reduction.
- 📥 **`logs/from-tenx`**, Processed events come back to the Collector on `:24225` via its OTLP/gRPC receiver. Keep enrichment processors off this pipeline so enrichment never re-fires on the return path; a Splunk destination takes one processor of its own (see [Sending to Splunk](#sending-to-splunk)).
- 📤 **Destinations**, Your OTel destination exporters (`elasticsearch`, `splunkhec`, `kafka`, `awss3`, …) consume the return pipeline and ship to the real destinations.

### What an event looks like on the way back

**Attributes, timestamps and body come back.** Resource attributes, log-record
attributes, timestamps and body return to the Collector, each with the same key
and the same value. The `LogRecord.body` carries the message verbatim in its
original `AnyValue` shape, so a `body.stringValue` is byte-for-byte unchanged.
Severity and the instrumentation scope do not come back: a returning record has
no severity and an empty scope.

**The resource-versus-log-record split comes back too.** Log10x reads the
incoming record as one flat set of top-level fields and notes which of them
arrived under `Resource`. The
[OTLP output](https://doc.log10x.com/run/output/event/otlp/) writes those back
under `Resource`, lifts the configured body field into `LogRecord.body`, and
writes every other top-level field as a log-record attribute. In each export,
records that share the same resource attributes go out under one `ResourceLogs`
entry.

A processor or exporter on the return path finds each attribute where it was
set. A destination exporter that maps resource attributes to its own fields
applies them as it would on the original record: the Splunk HEC exporter, for
example, takes a `com.splunk.sourcetype` resource attribute as the event's
sourcetype, over its own `sourcetype` setting.

What else changes between in and out depends on the Receiver app mode:

| Mode | Difference vs the event the Collector sent in |
|------|------------------------------------------------|
| Receive (default) | No attribute added, none removed, no value changed. Every attribute returns where it arrived, as described above. |
| Receive + `symbolMessageHashField <name>` | As above, plus one new field named `<name>` carrying the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The value of the field captured by `otelCollectorInputMessageField` (default `body`) is replaced with a compact encoded form. Each new template is sent once as its own LogRecord, with no body and the attributes `templateHash`, `template` and `tenx_tag` = `tenx-template`, and, for a template in its labelled encoding, also `templateEncoding`, `timestampFormat` and `timestampZone` when the record has them; route on `tenx_tag` to send templates to their own destination. All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

`symbolMessageHashField` is unset by default, which is what makes the first row true: the receive path adds nothing of its own to the record. The pattern hash is still computed and still rides the event inside the engine as `tenx_hash` for metrics and aggregation, it just does not reach the wire. Naming a field opts in, either as a launch argument (`tenx @run/input/forwarder/otel-collector @apps/receiver symbolMessageHashField my_custom_hash`) or as an environment variable of the same name.

Log10x reads the log line text via the JSON field configured by `otelCollectorInputMessageField` (default `body`); the `tag` field stamped by the input (from `service.name`, falling back to `k8s.pod.name`, then to the literal `"otel"`) becomes the event's source. All other resource and log-record attributes (`k8s.pod.name`, `k8s.namespace.name`, `service.name`, …) come through as flat top-level fields on the record. The [k8s initializer](https://doc.log10x.com/run/initialize/k8s/) reads the container, pod and namespace names from the `k8s.*` attributes, so per-container rate caps and k8s metric labels need no extra Collector processor.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/stream.yaml) | OTel Collector OTLP/gRPC input + output stream definitions |
    | [`conf/tenx-sidecar.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml) | Reference Collector config showing the two-pipeline split with no return-path processors |

## Quickstart

**1. Run Log10x:**

```bash
tenx @run/input/forwarder/otel-collector @apps/receiver groupJoinLines false
```

**2. Wire up your Collector config**, start from the sidecar recipe and add your real receivers + destination exporters. The `logs/to-tenx` pipeline carries everything from sources through enrichment to the `otlp/tenx` exporter; the `logs/from-tenx` pipeline carries the returning events directly to your destination exporters:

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

### Sending to Splunk

Start Log10x with compaction on and the options the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) needs, which its setup page explains:

```bash
tenx @run/input/forwarder/otel-collector @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false
```

The app expands compact events in Splunk. The return pipeline prepares the events for it in three ways:

- Each compact event carries the indexed field `tenx_time=sender`. Without it, the app takes an event's time from a timestamp in its own text where its template has one, in place of the time the Collector gave it.
- Each template record reaches the app's `tenx_dml` index as the sourcetype `tenx_dml_raw_json`, with the template as its event.
- Each compact event keeps the sourcetype `tenx_encoded`, by which the app finds it. The Splunk HEC exporter takes a `com.splunk.sourcetype` attribute of the record or its resource over its own `sourcetype` setting.

One `transform` processor on `logs/from-tenx` does all three, and the Splunk HEC exporter sends the compact events as `tenx_encoded`:

```yaml title="otelcol.yaml"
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

The `transform` processor and the `splunk_hec` exporter ship in `otelcol-contrib`. The HEC token must allow the `tenx_dml` index as well as the index of the compact events. On every event other than a template record, the processor adds `tenx_time`, removes `com.splunk.sourcetype` and lifts a field profile's `fields` map into the event's attributes.

For Splunk integration see the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) documentation. For Kubernetes deployment via the official OpenTelemetry Collector Helm chart see the [Helm sidecar overlay](https://doc.log10x.com/apps/receiver/deploy/#otel-collector).

## Cribl Stream and Cribl Edge

This setup sends compact events from Cribl Stream or Cribl Edge to Splunk. Log10x turns each event into a compact event, which holds the event's values and the id of its template, and sends each new template once as a template record. The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) expands compact events back to their original text at search time.

Log10x runs beside each Worker Node or Edge Node. Cribl's OpenTelemetry Destination sends each event to Log10x on port 4317, and Log10x sends the result back to Cribl's OpenTelemetry Source on port 24225. Cribl then sends the compact events and the template records to Splunk through its Splunk HEC Destination.

The Routes in step 5 are final and sit above your other Routes, so the Pipelines of your other Routes no longer see the sources sent to Log10x. Put each Function that changes or removes events, such as Mask, Drop, Sampling, Serialize or a Parser that rewrites `_raw`, at the top of the `to_tenx` Pipeline (above its Code Function) or in the Source's pre-processing Pipeline. Log10x then compacts the text Splunk would have indexed. Functions that only add fields, such as Lookup or a Parser that extracts fields, can go in the same places, and their fields reach Splunk as indexed fields.

**1. Run Log10x** beside each Worker Node or Edge Node, on the same host ([install on Linux](https://doc.log10x.com/install/linux/)) or in the same Kubernetes pod, with the options the Log10x App needs. If the source has a field profile (the list of fields its Splunk add-on reads), pass it as the last argument:

```bash
tenx @run/input/forwarder/otel-collector @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false @run/fields/<field profile>.yaml
```

Cribl's Event Breakers already split the stream into whole events, so `groupJoinLines false` turns off the Log10x step that joins lines into events.

On Kubernetes, add the `log10x/edge-10x` image with these arguments as a second container of each Worker or Edge pod, through the `extraContainers` value of the `cribl/logstream-workergroup` or `cribl/edge` Helm chart. The [install tools](https://doc.log10x.com/apps/mcp/tools/install/) of the Log10x MCP server write these values and the files below for a Worker Group or Fleet they find in the cluster.

**2. Add a Source and a Destination for Log10x** to the Worker Group or Fleet, under **Data > Sources** and **Data > Destinations** or in its `inputs.yml` and `outputs.yml`. The Source sets `extractLogs: true`, so each log record that comes back becomes its own Cribl event. The Destination sets `preserveNativeAnyValue: true` to pass the event text to Log10x as plain text, and `onBackpressure: block` to hold events back while Log10x is busy or stopped. Cribl then applies backpressure to the Sources, which holds back every event from them, including events on other Routes.

```yaml title="inputs.yml"
inputs:
  from_tenx:
    type: open_telemetry
    host: 0.0.0.0
    port: 24225
    protocol: grpc
    otlpVersion: 1.3.1
    extractLogs: true
    tls:
      disabled: true
```

```yaml title="outputs.yml"
outputs:
  to_tenx:
    type: open_telemetry
    protocol: grpc
    otlpVersion: 1.3.1
    endpoint: 127.0.0.1:4317
    preserveNativeAnyValue: true
    onBackpressure: block
    systemFields: []
    tls:
      disabled: true
```

**3. Add the Pipeline that sends events to Log10x.** Its Code Function turns each event into an OTLP log record, with the Splunk metadata as resource attributes and the text as the body. The OTLP Logs Function formats the record for the Destination and needs `preserveNativeAnyValue: true` as well.

```yaml title="pipelines/to_tenx/conf.yml"
functions:
  - id: code
    filter: "true"
    conf:
      code: |-
        // The Splunk event as one OTLP log record: its metadata as resource attributes,
        // its other fields as log-record attributes, its text as the body.
        const meta = ['host', 'source', 'sourcetype', 'index'];
        const res = { 'service.name': __e.sourcetype };
        for (const [k, name] of [['host', 'host.name'], ['source', 'com.splunk.source'],
            ['sourcetype', 'com.splunk.sourcetype'], ['index', 'com.splunk.index']]) {
          if (__e[k] != null) res[name] = __e[k];
        }
        const attrs = {};
        for (const k of Object.keys(__e)) {
          if (!k.startsWith('_') && !k.startsWith('cribl') && !meta.includes(k) && __e[k] != null) attrs[k] = __e[k];
        }
        // Nanoseconds as a string, from whole microseconds, so no digits are rounded.
        const rec = { time_unix_nano: String(Math.round(__e._time * 1e6)) + '000', body: __e._raw, attributes: attrs };
        for (const k of Object.keys(__e)) { if (!k.startsWith('__') && k !== '_time') delete __e[k]; }
        __e.resource = { attributes: res };
        __e.scope_logs = [{ scope: { name: 'cribl' }, log_records: [rec] }];
  - id: otlp_logs
    filter: "true"
    conf:
      preserveNativeAnyValue: true
```

**4. Add the Pipeline for the way back.** This Pipeline sends each template record to the `tenx_dml` index with the sourcetype `tenx_dml_raw_json`. Each compact event goes to the compact index (`<compact index>` in the code), whatever its original index, with the sourcetype `tenx_encoded` and the host and source of the original event. Two of its indexed fields are for the Log10x App. `tenx_sourcetype` holds the original sourcetype, whose field extractions the app applies. `tenx_time=sender` makes the app use the time Cribl gave the event instead of a timestamp in the event's text.

```yaml title="pipelines/from_tenx/conf.yml"
functions:
  - id: code
    filter: "true"
    conf:
      code: |-
        // A record from the Receiver as the Splunk event the Log10x App reads.
        const a = __e.attributes || {};
        const ra = (__e.resource && __e.resource.attributes) || {};
        let out;
        if (a.tenx_tag === 'tenx-template') {
          const t = { templateHash: a.templateHash, template: a.template };
          for (const k of ['templateEncoding', 'timestampFormat', 'timestampZone']) { if (a[k] != null) t[k] = a[k]; }
          out = { _raw: JSON.stringify(t), index: 'tenx_dml', sourcetype: 'tenx_dml_raw_json', source: 'tenx-template', host: ra['host.name'] || 'tenx' };
        } else {
          out = Object.assign({}, a.fields, a);
          delete out.fields;
          Object.assign(out, {
            _raw: typeof __e.body === 'string' ? __e.body : JSON.stringify(__e.body),
            index: '<compact index>',
            sourcetype: 'tenx_encoded',
            host: ra['host.name'],
            source: ra['com.splunk.source'],
            tenx_sourcetype: ra['com.splunk.sourcetype'],
            tenx_time: 'sender' });
        }
        for (const k of Object.keys(__e)) { if (!k.startsWith('__') && k !== '_time') delete __e[k]; }
        Object.assign(__e, out);
        // Round _time to the microsecond, the precision it was sent with.
        __e._time = Math.round(__e._time * 1e6) / 1e6;
```

**5. Route the events.** The first Route sends what comes back from Log10x to Splunk, and the second sends the events its filter matches to Log10x. Put both above your other Routes, in this order. Both have the Final flag on, so no later Route takes these events, and each event reaches Splunk once.

```yaml title="pipelines/route.yml"
routes:
  - id: from_tenx
    name: from_tenx
    filter: __inputId=='open_telemetry:from_tenx'
    pipeline: from_tenx
    output: <Splunk HEC Destination>
    final: true
  - id: to_tenx
    name: to_tenx
    filter: <filter of the chosen sources, such as sourcetype=='XmlWinEventLog'>
    pipeline: to_tenx
    output: to_tenx
    final: true
```

**6. Set up Splunk.** Create the `tenx_dml` index and the compact index, allow both on the HEC token of the Splunk HEC Destination, and set up the Log10x App as the app's [setup page](https://doc.log10x.com/apps/receiver/compact/splunk/) shows.

**7. Check that it works.** Above the Route to Log10x, add a Route with the same filter, a Pipeline that sets a baseline index, and the Splunk HEC Destination, with the Final flag off. This Route sends an unchanged copy of each event to the baseline index. If Functions that change events sit in the `to_tenx` Pipeline, add them to the baseline Pipeline too. Compare the two copies with the [searches](https://doc.log10x.com/run/input/forwarder/splunkUF/#receiver-beside-a-heavy-forwarder) of the heavy forwarder setup, then remove the Route.

We ran this setup with Cribl 4.21.2 and Splunk Enterprise 10.4.3. Every event carried one indexed field and went to Splunk twice, once through Log10x and once unchanged to a baseline index.

| Cribl | Events | Compact | Original text | Template records indexed | Same as baseline |
|-------|--------|---------|---------------|--------------------------|------------------|
| Stream, one Worker Node | 20,000 Kubernetes JSON | 19,998 | 2 | 3,306 of 3,306 sent | 20,000 |
| Stream, one Worker Node | 20,000 Windows Security XML | 19,003 | 997 | 120 of 120 sent | 20,000 |
| Stream Worker Group on Kubernetes | 5,000 Kubernetes JSON | 4,998 | 2 | 2,937 of 2,937 sent | 5,000 |
| Edge Fleet on Kubernetes | 5,000 Kubernetes JSON | 4,998 | 2 | 2,937 of 2,937 sent | 5,000 |

The last column counts the events that match their baseline copy in text, time to the microsecond, host, source and indexed field, when read through `tx`, the Log10x App's search macro that expands compact events. Each run used a field profile, which keeps an event as its original text when its compact form would save too little.
