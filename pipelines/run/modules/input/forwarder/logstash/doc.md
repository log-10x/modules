---
icon: simple/logstash
---

Log10x runs as a [sidecar](https://doc.log10x.com/engine/launcher/sidecar) beside Logstash, which sends it each event as newline-delimited JSON over TCP and takes the event back the same way. Before Logstash ships the event to Elasticsearch, OpenSearch, Splunk, S3, Kafka or another destination, Log10x reports on it, filters it or compacts it.

## Architecture

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📂 Sources</div><div style='font-size: 10px;'>file, beats, http</div>"] --> F["<div style='font-size: 14px;'>🧪 ingest pipeline</div><div style='font-size: 10px;'>enrichment filters</div>"]
    F --> B["<div style='font-size: 14px;'>📤 tcp output</div><div style='font-size: 10px;'>json_lines :5044</div>"]
    B --> E["<div style='font-size: 14px;'>⚡ 10x Engine</div><div style='font-size: 10px;'>Report/Receive/Optimize</div>"]
    E --> C["<div style='font-size: 14px;'>📥 tcp input</div><div style='font-size: 10px;'>json_lines :5045</div>"]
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

- 📂 **Sources**: the existing Logstash inputs, such as `file`, `beats`, `tcp` and `http`, feed the `ingest` pipeline.
- 🧪 **ingest pipeline**: the enrichment filters, such as `grok`, `mutate`, `kv`, `geoip` and `date`, run here once, before the event goes to Log10x. The pipeline also stamps a `tag` field, which Log10x reads as the event's source.
- 📤 **tcp output** → Log10x: Logstash's `tcp` output plugin (`codec => json_lines`) sends the enriched event to the Log10x sidecar on TCP `:5044`. On Linux and macOS the `unix` output plugin can use a Unix socket instead.
- ⚡ **10x Engine**: the Receiver app filters events by rate or policy and can compact them to reduce volume.
- 📥 **tcp input → destinations pipeline**: processed events come back to Logstash on `:5045`, where a separate `destinations` pipeline holds the real destinations in its `output` block. The `ingest` filters do not run again, because Logstash's [multi-pipeline routing](https://www.elastic.co/guide/en/logstash/current/multiple-pipelines.html) keeps each pipeline's filter chain separate.
- 📤 **Destinations**: the `tag` field comes back unchanged, so destinations that route on it, such as a Splunk index, S3 prefix or Kafka topic, behave the same as without Log10x.

### What an event looks like on the way back

Every field of the original Logstash event comes back to your `destinations` pipeline with the same name and in the same position. What changes depends on the Receiver app mode:

| Mode | Difference vs the event Logstash sent in |
|------|------------------------------------------|
| Receive (default) | None. Same record. |
| Receive + `symbolMessageHashField <name>` | Adds one new field with the symbol-pattern hash (a stable identifier for the message pattern, usable as a dedup key, metric dimension, or correlation ID). |
| `receiverOptimize true` | The value of the message field (`message` by default, or whatever `logstashInputMessageField` is set to) is replaced with a compact encoded form. A separate event with `tag` set to `tenx-template` is emitted with the template needed to decode it. All other fields stay verbatim. |
| `receiverOptimize true` + `symbolMessageHashField <name>` | Both of the above. |

`symbolMessageHashField` is unset by default, so in Receive mode the record comes back exactly as it arrived. The engine still computes the pattern hash and keeps it as `tenx_hash` for metrics and aggregation, but leaves it off the event that goes back to Logstash.

To add the hash to the event, name a field in a launch argument (`tenx @run/input/forwarder/logstash @apps/receiver symbolMessageHashField my_custom_hash`) or in an environment variable of the same name.

Log10x uses the `tag` field as the event's `source` for rate-based grouping. The message text comes from the `message` field unless `logstashInputMessageField` names another.

When the Receiver app is configured with `k8sExtractorName: fluentK8s`, Log10x also reads the `kubernetes.*` sub-object into pod and container metadata fields, which message-pattern and rate filtering use.

??? tenx-keyfiles "Key Files"

    | File | Purpose |
    |------|---------|
    | [`stream.yaml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/stream.yaml) | Logstash JSON socket input + output stream definitions |
    | [`conf/pipelines.yml`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/pipelines.yml) | Two-pipeline driver that wires the `ingest` and `destinations` legs together |
    | [`conf/tenx-ingest.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/tenx-ingest.conf) | Sources, enrichment filters, and the `tcp` handoff to Log10x on `:5044` |
    | [`conf/tenx-destinations.conf`](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/logstash/conf/tenx-destinations.conf) | `tcp` input on `:5045` for processed events, plus the `output` block holding your real destinations |

## Quickstart

**1. Run Log10x:**

```bash
tenx @run/input/forwarder/logstash @apps/receiver groupJoinLines false
```

**2. Wire up your Logstash config.** The recipe's `pipelines.yml` runs an ingest leg that ends in `tcp { codec => json_lines }` beside a destinations leg that starts with `tcp { codec => json_lines }`:

```yaml title="pipelines.yml"
- pipeline.id: ingest
  path.config: "${TENX_MODULES}/pipelines/run/modules/input/forwarder/logstash/conf/tenx-ingest.conf"

- pipeline.id: destinations
  path.config: "${TENX_MODULES}/pipelines/run/modules/input/forwarder/logstash/conf/tenx-destinations.conf"
```

**3. Point the `ingest` pipeline at your own sources.** Replace the recipe's default `file` input over `/var/log/containers/*.log`, and keep the `mutate` that stamps `tag` and the `tcp` output on `:5044`:

```ruby title="tenx-ingest.conf"
input {
  # ... your real sources. Join multi-line events in the input, for a file:
  # file {
  #   path  => "/var/log/app.log"
  #   codec => multiline {
  #     pattern => "^\d{4}-\d{2}-\d{2}"   # an event starts at a date
  #     negate => true
  #     what => "previous"
  #     auto_flush_interval => 1
  #   }
  # }
}
filter {
  mutate {
    add_field => { "tag" => "logstash" }
  }
}
output {
  tcp {
    host  => "127.0.0.1"
    port  => 5044
    codec => json_lines
  }
}
```

**4. Point the `destinations` pipeline at your real outputs.** The recipe defaults to `stdout` for testing:

```ruby title="tenx-destinations.conf"
input {
  tcp {
    host  => "0.0.0.0"
    port  => 5045
    codec => json_lines
  }
}
output {
  # ... your real destinations ...
}
```

These steps work with any stock Logstash build, OSS or the Elastic distribution. For Kubernetes deployment via the official `elastic/logstash` Helm chart, see the [Helm sidecar overlay](https://doc.log10x.com/apps/receiver/deploy/#logstash).
