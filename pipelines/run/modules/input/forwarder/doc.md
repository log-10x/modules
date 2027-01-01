---
icon: simple/fluentbit
---

Log10x runs [in-path](https://doc.log10x.com/engine/launcher/sidecar) with a log forwarder and processes the events it collects before they ship to destinations such as Splunk, Elasticsearch and S3.

Depending on the forwarder, Log10x runs as a sidecar container, as an embedded image, as an add-on or as a file relay.

| Runs as | Forwarders |
|---------|------------|
| A `log10x/edge-10x` sidecar container, added through a values or kustomize overlay | Fluentd, Fluent Bit, Logstash, OTel Collector, Vector, Cribl |
| The embedded image `log10x/filebeat-10x`, swapped in for the forwarder's image | Filebeat |
| An [add-on](https://doc.log10x.com/run/input/forwarder/splunkUF/) that the forwarder starts on Linux x86_64 hosts | Splunk UF |
| A file relay | Datadog Agent |

Cribl Stream and Cribl Edge send events to Log10x over OTLP and receive them back, as the [Cribl](https://doc.log10x.com/run/input/forwarder/cribl/) page shows.

Two Log10x apps run on these events:

- The [Reporter](https://doc.log10x.com/apps/reporter/) is a read-only DaemonSet beside the forwarder.
- The [Receiver](https://doc.log10x.com/apps/receiver/) acts on events with pass, sample, [compact](https://doc.log10x.com/apps/receiver/#compact), tier_down, offload and drop.
