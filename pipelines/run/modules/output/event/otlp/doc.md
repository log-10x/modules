---
icon: simple/opentelemetry
---

Sends events to an OpenTelemetry Collector, or any OTLP receiver, over [gRPC](https://opentelemetry.io/docs/specs/otlp/).

Each event becomes one OTLP `LogRecord`. The field that [`outputOtlpBodyField`](#outputotlpbodyfield) names becomes the body, and every other top-level field becomes an attribute.

For an example configuration, see the [OpenTelemetry Collector forwarder output](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/forwarder/otel-collector/stream.yaml).
