---
icon: simple/elastic
---

Publish [TenXSummary](https://doc.log10x.com/api/js/#TenXSummary) instance values as metric counters to an [ElasticSearch Micrometer](https://docs.micrometer.io/micrometer/reference/implementations/elastic.html) registry.

Included in the [Compiler](https://doc.log10x.com/engine/flavors/#compiler) flavor of the 10x Engine.

Query these metrics with Elasticsearch aggregations:

```json
GET tenx-metrics-*/_search
{
  "size": 0,
  "aggs": {
    "by_severity": {
      "terms": { "field": "severity_level.keyword", "size": 10 }
    }
  }
}
```
