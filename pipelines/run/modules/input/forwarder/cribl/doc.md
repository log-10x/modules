---
icon: material/pipe
---

Log10x runs beside each Cribl Worker Node or Edge Node and compacts the events a Route sends to it on their way to Splunk, so Splunk indexes less. A compact event holds an event's values and the id of its template, the structure it shares with other events of its kind. Compact events go to one compact index, and each new template goes once to the `tenx_dml` index as a template record. The [Log10x App](https://doc.log10x.com/apps/receiver/compact/splunk/), a Splunk app, expands compact events back to their original text at search time through its `tx` search macro.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>Cribl Sources</div>"] --> B["<div style='font-size: 14px;'>🧪 Cribl</div><div style='font-size: 10px;'>Worker Node or Edge Node</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ Log10x</div><div style='font-size: 10px;'>OTLP/gRPC :4317</div>"]
    E --> C["<div style='font-size: 14px;'>📥 OpenTelemetry Source</div><div style='font-size: 10px;'>Cribl :24225</div>"]
    C --> H["<div style='font-size: 14px;'>📤 Splunk HEC Destination</div><div style='font-size: 10px;'>compact events, template records</div>"]
    H --> D["<div style='font-size: 14px;'>🔍 Splunk</div><div style='font-size: 10px;'>Log10x App</div>"]

    classDef input fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef filter fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef engine fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A input
    class B filter
    class C filter
    class H filter
    class D output
    class E engine
```

</div>

Cribl's OpenTelemetry Destination sends each event to Log10x on port 4317, and Log10x sends the result back to Cribl's OpenTelemetry Source on port 24225. Cribl then sends the compact events and the template records to Splunk through its Splunk HEC Destination.

## Setup

!!! warning "Existing Pipelines"

    The Routes to and from Log10x are final and sit above every other Route, so the Pipelines of the other Routes no longer receive the sources sent to Log10x. Put each Function that changes or removes events, such as Mask, Drop, Sampling, Serialize or a Parser that rewrites `_raw`, in the Source's pre-processing Pipeline or at the top of the `to_tenx` Pipeline, above its Code Function. That way Log10x compacts the same text Splunk would otherwise have indexed. Functions that only add fields, such as Lookup or a Parser that extracts fields, can go in the same places, and their fields reach Splunk as indexed fields.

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

    The last argument names the source's field profile, a file that lists the fields the source's Splunk add-on reads. With it, Log10x keeps an event as its original text when its compact form would save too little. Profiles ship for Kubernetes JSON (`kubernetes-json`), Windows Security in classic and XML form (`windows-security-classic`, `windows-security-xml`), Sysmon (`sysmon`), FortiGate (`fortigate`) and Splunk Stream DNS, IP and TCP (`stream-dns`, `stream-ip`, `stream-tcp`). Leave the argument out for other sources.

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

    Between the two Routes of step 6, add a Route with the same filter as `to_tenx` and the Final flag off, sending to the Splunk HEC Destination. Give it a Pipeline that sets a baseline index. If Functions that change events sit in the `to_tenx` Pipeline, add them to the baseline Pipeline too.

    While this Route runs, Splunk indexes each chosen event twice: once compact and once unchanged in the baseline index. Compare the two copies with the [comparison searches](https://doc.log10x.com/run/input/forwarder/splunkUF/#receiver-beside-a-heavy-forwarder), then remove the Route.

## Results

We ran this setup with Cribl 4.21.2 and Splunk Enterprise 10.4.3. Every event carried one indexed field and went to Splunk twice, once through Log10x and once unchanged to a baseline index. Each run used the field profile of step 2, so an event whose compact form would save too little stayed as its original text.

| Cribl | Events | Compact | Original text | Template records indexed | Same as baseline |
|-------|--------|---------|---------------|--------------------------|------------------|
| Stream, one Worker Node | 20,000 Kubernetes JSON | 19,998 | 2 | 3,306 of 3,306 sent | 20,000 |
| Stream, one Worker Node | 20,000 Windows Security XML | 19,003 | 997 | 120 of 120 sent | 20,000 |
| Stream Worker Group on Kubernetes | 5,000 Kubernetes JSON | 4,998 | 2 | 2,937 of 2,937 sent | 5,000 |
| Edge Fleet on Kubernetes | 5,000 Kubernetes JSON | 4,998 | 2 | 2,937 of 2,937 sent | 5,000 |

The last column counts the events that match their baseline copy in text, time to the microsecond, host, source and indexed field, when read through `tx`.
