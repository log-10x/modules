# Log10x Modules

[Log10x](https://www.log10x.com/?utm_source=github&utm_medium=readme&utm_campaign=modules&utm_content=hero) reduces the volume and cost of logs before they reach Splunk, Datadog, Elasticsearch and other log platforms. This repository holds the YAML and JavaScript modules that define its apps and pipelines.

Every Log10x install includes these modules. The settings for them live in the [config](https://github.com/log-10x/config) repository.

## Get started

- **With an AI assistant:** the [MCP server](https://doc.log10x.com/install/#get-started) scans a Kubernetes cluster and AWS account, then returns an install plan for the Reporter, Receiver or Retriever.
- **By hand:** [install the engine](https://doc.log10x.com/install/), then follow the setup guide of an app.

To turn a module on, add its config folder to the `include` list of an app's `config.yaml`. This one publishes metrics to Datadog:

```yaml
include:
  - run/output/metric/datadog
```

## Apps

| App | What it does | Setup |
|-----|--------------|-------|
| [Reporter](https://doc.log10x.com/apps/reporter/) | Shows which log patterns drive cost before they reach the log platform. | [Run](https://doc.log10x.com/apps/reporter/run/) |
| [Receiver](https://doc.log10x.com/apps/receiver/) | Caps the volume of each log pattern. Each service sets the action for lines over the cap: pass, sample, compact, tier down, offload or drop. | [Run](https://doc.log10x.com/apps/receiver/run/) |
| [Retriever](https://doc.log10x.com/apps/retriever/) | Searches logs kept in S3 and sends the matching lines to a log platform on demand. | [Run](https://doc.log10x.com/apps/retriever/run/) |
| [Compiler](https://doc.log10x.com/compile/) | Optional. Builds symbol libraries from source code and binaries. | [Test](https://doc.log10x.com/compile/test/) |

To estimate savings from logs already in a log platform, use the [Log10x MCP server](https://github.com/log-10x/log10x-mcp).

## Find a module

```
apps/                 App definitions
pipelines/run/        Reads log events, groups them, writes events and metrics
pipelines/compile/    Scans source code and builds symbol libraries
pipelines/shared/     Startup and monitoring, used by both pipelines
lib/script/           JavaScript API definitions
```

Each module folder holds a `module.yaml`, which declares its options, and the scripts and stream definitions it uses.

**Run pipeline**, under `pipelines/run/`:

| Type | Examples | Docs |
|------|----------|------|
| Forwarder input | fluentd, fluentbit, filebeat, logstash, otel-collector, splunkUF | [Forwarders](https://doc.log10x.com/run/input/forwarder/) |
| Analyzer input | splunk, elasticsearch, datadogLogs, cloudwatchLogs | [Analyzers](https://doc.log10x.com/run/input/analyzer/) |
| Transform | script, fields, timestamp, structure | [Transform](https://doc.log10x.com/run/transform/) |
| Event output | stdout, file, http, unix | [Event output](https://doc.log10x.com/run/output/event/) |
| Metric output | prometheus, datadog, cloudwatch | [Metric output](https://doc.log10x.com/run/output/metric/) |

**Compile pipeline**, under `pipelines/compile/`:

| Type | Examples | Docs |
|------|----------|------|
| Pull | github, docker, helm, s3 | [Pull](https://doc.log10x.com/compile/pull/) |
| Scanner | javaParser, pythonAST, scalameta, antlr, bytecode | [Scan](https://doc.log10x.com/compile/scan/) |

Reference: [configuration](https://doc.log10x.com/config/), [API](https://doc.log10x.com/api/), [engine](https://doc.log10x.com/engine/pipeline/).

## License

The module definitions are [MIT licensed](LICENSE).

The Log10x engine is free on up to 10 nodes with no licence token, and priced per node above that. See [pricing](https://www.log10x.com/pricing).
