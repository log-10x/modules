---
icon: simple/datadog
---

Publishes [TenXSummary](https://doc.log10x.com/api/js/#TenXSummary) values to Datadog as [distribution](https://docs.datadoghq.com/metrics/distributions/) points, named `log10x.<aggregator>_<counter>`, for example `log10x.emitted_events_summaryBytes`.

## :material-tag-outline: What Datadog counts

Every node sends the same tag sets, and Datadog merges their points. A query such as `sum:log10x.emitted_events_summaryBytes{*}.as_count()` returns the fleet's exact total.

The default publishes the 200 largest tag sets ([`topSeries`](#datadogtopseries)), which Datadog bills as 4,000 custom metrics on any number of nodes. A distribution counts as five custom metrics for each tag set: count, sum, min, max and avg.

[`tagFields`](#datadogtagfields) lists the tags on each series.
