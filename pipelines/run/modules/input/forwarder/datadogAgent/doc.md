---
icon: simple/datadog
---

In a **file relay**, [Fluent Bit + 10x](../fluentbit/) reads the application's log files, filters and optionally compacts the events, and writes them to a second folder. The Datadog Agent ships that folder to Datadog and keeps its own buffering, retries and metadata enrichment.

Use it on VMs and hosts where the Datadog Agent already runs for metrics, APM and logs. On Kubernetes, run [Fluent Bit](../fluentbit/) or the [OTel Collector](../otel-collector/) as the log forwarder, sending to Datadog through its HTTP API output plugin.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📝 App Logs</div><div style='font-size: 10px;'>Folder A</div>"] --> B["<div style='font-size: 14px;'>🔧 Fluent Bit</div><div style='font-size: 10px;'>+ 10x sidecar</div>"]
    B --> C["<div style='font-size: 14px;'>📂 Processed</div><div style='font-size: 10px;'>Folder B</div>"]
    C --> D["<div style='font-size: 14px;'>📤 DD Agent</div><div style='font-size: 10px;'>monitors B</div>"]
    D --> E["<div style='font-size: 14px;'>🐶 Datadog</div><div style='font-size: 10px;'>Intake API</div>"]

    classDef logs fill:#2563eb,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef fluentbit fill:#ea580c,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef processed fill:#7c3aed,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef agent fill:#632CA6,stroke:#4F2684,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef datadog fill:#16a34a,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A logs
    class B fluentbit
    class C processed
    class D agent
    class E datadog
```

</div>

### File relay

| Part | What it does |
|------|--------------|
| Fluent Bit + 10x | Reads the application's log files in Folder A and writes the processed events to Folder B |
| Agent | The stock Agent, with a standard `logs_config` for Folder B. It keeps tagging, host metadata, buffering and retries |

??? tenx-keyfiles "Key Files"

    This module uses the [Fluent Bit forwarder module](../fluentbit/):

    | File | Purpose |
    |------|---------|
    | [`fluentbit/conf/tenx-sidecar.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/fluentbit/conf/tenx-sidecar.conf) | Reference Fluent Bit config showing the 10x sidecar handoff |
