---
icon: material/pipe
---

Log10x runs beside each Cribl Worker Node or Edge Node and compacts the events a Route sends to it before Cribl sends them on to Splunk. The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) expands them back to their original text at search time.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>Cribl Sources</div>"] --> B["<div style='font-size: 14px;'>🧪 Cribl</div><div style='font-size: 10px;'>Worker Node or Edge Node</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ Log10x</div><div style='font-size: 10px;'>OTLP/gRPC :4317</div>"]
    E --> C["<div style='font-size: 14px;'>🧪 Cribl</div><div style='font-size: 10px;'>OTLP :24225 → Splunk HEC</div>"]
    C --> D["<div style='font-size: 14px;'>🔍 Splunk</div><div style='font-size: 10px;'>Log10x App</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C filter
    class D output
    class E engine
```

</div>

### Data Flow

- 📂 **Sources**: a Route sends the events its filter matches to the `to_tenx` Pipeline.
- 🧪 **`to_tenx`**: the Pipeline turns each event into an OTLP log record, and the OpenTelemetry Destination sends it to Log10x on port 4317.
- ⚡ **Log10x**: each event becomes a compact event, its values plus the id of its template. Each new template goes out once as a template record.
- 📥 **`from_tenx`**: the OpenTelemetry Source takes both back on port 24225, and the Pipeline sets their index and sourcetype.
- 🔍 **Splunk**: the Splunk HEC Destination sends compact events to the compact index and template records to `tenx_dml`. The Log10x App expands compact events through its `tx` search macro.

## Setup

!!! tip "Kubernetes"

    The [install tools](https://doc.log10x.com/apps/mcp/tools/install/) of the Log10x MCP server, which AI assistants use, write the Helm values and the Cribl files of these steps for a Worker Group or Fleet they find in the cluster.

??? tenx-step-deploy "Step 1: Set up Splunk"

    Create the `tenx_dml` index and a compact index of any name, and allow both on the HEC token of the Splunk HEC Destination. Step 5 writes the compact index's name into its Pipeline. Then set up the Log10x App as its [setup page](https://doc.log10x.com/apps/receiver/compact/splunk/) shows.

??? tenx-run "Step 2: Run Log10x"

    Run Log10x beside each Worker Node or Edge Node, with the options the [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/) needs. Cribl sends and receives OTLP (OpenTelemetry protocol), so Log10x runs its OpenTelemetry input, `@run/input/forwarder/otel-collector`.

    === "Kubernetes"

        Add the `log10x/edge-10x` image as a second container of each Worker or Edge pod, through the `extraContainers` value of the `cribl/logstream-workergroup` or `cribl/edge` Helm chart. Containers of one pod share its network, so the Destination of step 3 reaches Log10x on `127.0.0.1:4317`.

        ```yaml
        extraContainers:
          - name: log10x
            image: log10x/edge-10x
            args: ["@run/input/forwarder/otel-collector", "@apps/receiver", "receiverOptimize", "true", "varMaxRecurIndexes", "0", "timestampZone", "UTC", "timestampMaxPerObject", "1", "groupJoinLines", "false", "@run/fields/<field profile>.yaml"]
            resources:
              requests: {cpu: 500m, memory: 512Mi}
              limits: {memory: 1Gi}
        ```

    === "Host"

        Install Log10x on the host of the Worker Node or Edge Node ([Linux](https://doc.log10x.com/install/linux/)) and run:

        ```bash
        tenx @run/input/forwarder/otel-collector @apps/receiver receiverOptimize true varMaxRecurIndexes 0 timestampZone UTC timestampMaxPerObject 1 groupJoinLines false @run/fields/<field profile>.yaml
        ```

    The last argument names the source's field profile. With it, Log10x keeps an event as its original text when compacting would save too little. Leave it out for a source with no profile.

    | Source | Profile |
    |--------|---------|
    | Kubernetes JSON | `kubernetes-json` |
    | Windows Security, classic | `windows-security-classic` |
    | Windows Security, XML | `windows-security-xml` |
    | Sysmon | `sysmon` |
    | FortiGate | `fortigate` |
    | Splunk Stream DNS, IP, TCP | `stream-dns`, `stream-ip`, `stream-tcp` |

    Cribl's Event Breakers already split the stream into whole events. `groupJoinLines false` turns off the Log10x step that joins lines into events.

??? tenx-step-config "Step 3: Source and Destination"

    Add a Source and a Destination for Log10x to the Worker Group or Fleet, under **Data > Sources** and **Data > Destinations** or in its `inputs.yml` and `outputs.yml`.

    The Source sets `extractLogs: true`, so each log record that comes back becomes its own Cribl event.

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

    The Destination sets `preserveNativeAnyValue: true` to pass the event text to Log10x as plain text. Its `onBackpressure: block` keeps each event in Cribl until Log10x accepts it. While Log10x is busy or stopped, Cribl applies backpressure to the Sources, which pauses all their events, including those on other Routes.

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

??? tenx-transform "Step 4: Pipeline to Log10x"

    The Code Function of this Pipeline turns each event into an OTLP log record, with the Splunk metadata as resource attributes and the text as the body. The OTLP Logs Function formats the record for the Destination and needs `preserveNativeAnyValue: true` as well.

    Functions from the Pipelines these sources used before, such as Mask, Drop, Sampling or Lookup, go at the top of this Pipeline, above the Code Function.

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

??? tenx-transform "Step 5: Pipeline back"

    This Pipeline sends each template record to the `tenx_dml` index with the sourcetype `tenx_dml_raw_json`. Each compact event goes to the compact index (`<compact index>` in the code), whatever its original index, with the sourcetype `tenx_encoded` and the host and source of the original event.

    Each compact event carries two indexed fields for the Log10x App. `tenx_sourcetype` holds the original sourcetype, so the app applies that sourcetype's field extractions. `tenx_time=sender` makes the app use the time Cribl gave the event in place of a timestamp in the event's text.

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

??? tenx-cribl "Step 6: Routes"

    The first Route sends what comes back from Log10x to Splunk, and the second sends the events its filter matches to Log10x. Put both above the other Routes, in this order. With the Final flag on, no later Route takes these events, and each event reaches Splunk once.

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

??? tenx-validate "Step 7: Check results"

    Search the compact index through the app's `tx` macro, for example `` index=<compact index> `tx` ``. The events come back as their original text.

    A new template takes about a minute to reach the indexers. Until then its compact events come back unexpanded, with `tenx_expand_refused` set to `no-template`.
