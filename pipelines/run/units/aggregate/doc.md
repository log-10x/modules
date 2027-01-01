---
icon: material/sigma
---

Counts events in groups, by the values of the fields listed, and publishes the totals to [metric outputs](https://doc.log10x.com/run/output/metric) (Prometheus, Datadog, CloudWatch).

### :material-table: How It Works

Each aggregator keeps a table in memory, with one row for each combination of field values.

When the table passes an [event count](#aggregatorflushthreshold), such as 1000, or an [interval](#aggregatorflushinterval), such as 2 seconds, each row is written to the [outputs](https://doc.log10x.com/run/output/) as a [TenXSummary](https://doc.log10x.com/api/js/#TenXSummary).
Once summaries are flushed, the table is cleared for the next set of events.

###  :material-cog-transfer-outline: Workflow

The aggregation process follows these key steps:

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📥 Receive</div><div style='font-size: 10px; text-align: center;'>TenXObjects</div>"] --> B["<div style='font-size: 14px;'>🔍 Extract</div><div style='font-size: 10px; text-align: center;'>Field Values</div>"]
    B --> C["<div style='font-size: 14px;'>🗃️ Group</div><div style='font-size: 10px; text-align: center;'>In-Memory Table</div>"]
    C --> D{"<div style='font-size: 14px;'>⏰ Trigger</div><div style='font-size: 10px; text-align: center;'>Threshold/Interval</div>"}
    D -->|Yes| E["<div style='font-size: 14px;'>📊 Generate</div><div style='font-size: 10px; text-align: center;'>TenXSummaries</div>"]
    D -->|No| C
    E --> F["<div style='font-size: 14px;'>📤 Flush</div><div style='font-size: 10px; text-align: center;'>To Output</div>"]
    F --> G["<div style='font-size: 14px;'>🧹 Clear</div><div style='font-size: 10px; text-align: center;'>Table</div>"]
    G --> A
    
    classDef receive fill:#7c3aed88,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef extract fill:#9333ea88,stroke:#7c3aed,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef group fill:#2563eb88,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef trigger fill:#059669,stroke:#047857,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef generate fill:#dc2626,stroke:#b91c1c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef flush fill:#ea580c88,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef clear fill:#7c2d12,stroke:#9a3412,color:#ffffff,stroke-width:2px,rx:8,ry:8
    
    class A receive
    class B extract
    class C group
    class D trigger
    class E generate
    class F flush
    class G clear
```

</div>

<div style="text-align: center;">
<button onclick="enlargeAggregateDiagram(this)" class="md-button md-button--primary" style="margin: 10px;">
    Click to enlarge
</button>
</div>

<script>
function enlargeAggregateDiagram(button) {
    const aggregateDiagramCode = `graph LR
    A["<div style='font-size: 14px;'>📥 Receive</div><div style='font-size: 10px; text-align: center;'>TenXObjects</div>"] --> B["<div style='font-size: 14px;'>🔍 Extract</div><div style='font-size: 10px; text-align: center;'>Field Values</div>"]
    B --> C["<div style='font-size: 14px;'>🗃️ Group</div><div style='font-size: 10px; text-align: center;'>In-Memory Table</div>"]
    C --> D{"<div style='font-size: 14px;'>⏰ Trigger</div><div style='font-size: 10px; text-align: center;'>Threshold/Interval</div>"}
    D -->|Yes| E["<div style='font-size: 14px;'>📊 Generate</div><div style='font-size: 10px; text-align: center;'>TenXSummaries</div>"]
    D -->|No| C
    E --> F["<div style='font-size: 14px;'>📤 Flush</div><div style='font-size: 10px; text-align: center;'>To Output</div>"]
    F --> G["<div style='font-size: 14px;'>🧹 Clear</div><div style='font-size: 10px; text-align: center;'>Table</div>"]
    G --> A
    
    classDef receive fill:#7c3aed88,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef extract fill:#9333ea88,stroke:#7c3aed,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef group fill:#2563eb88,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef trigger fill:#059669,stroke:#047857,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef generate fill:#dc2626,stroke:#b91c1c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef flush fill:#ea580c88,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef clear fill:#7c2d12,stroke:#9a3412,color:#ffffff,stroke-width:2px,rx:8,ry:8
    
    class A receive
    class B extract
    class C group
    class D trigger
    class E generate
    class F flush
    class G clear`;
    
    if (window.enlargeDiagram) {
        window.enlargeDiagram(button, aggregateDiagramCode);
    }
}
</script>

### :material-group: Grouped Instances

A [stack trace](https://doc.log10x.com/run/transform/group/) counts as one event.

### :material-sigma: Summary Fields

Each generated [TenXSummary](https://doc.log10x.com/api/js/#TenXSummary) instance provides access to the following intrinsic fields:

| Field                                                                            | Description                                                                                                                                                                                                                                                                                           |
|----------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|              
| [summaryVolume](https://doc.log10x.com/api/js/#TenXSummary+summaryVolume)         | Number of TenXObjects aggregated into this summary instance                                                                                                                                                                                                                                           |
| [summaryBytes](https://doc.log10x.com/api/js/#TenXSummary+summaryBytes)           | Accumulative number of bytes in the `text` field value of TenXObjects aggregated into this instance                                                                                                                                                                                                   |
| [summaryValues](https://doc.log10x.com/api/js/#TenXSummary+summaryValues)         | Array of values by which TenXObjects were aggregated into this instance. This value commonly specifies [metric tags](https://www.baeldung.com/micrometer#1-tags) when writing TenXSummaries to [time-series](https://doc.log10x.com/run/output/metric/) outputs.                                       |
| [summaryTotals](https://doc.log10x.com/api/js/#TenXSummary+summaryTotals)         |The sum values of the [aggregatorTotalFields](https://doc.log10x.com/run/aggregate/#aggregatortotalfields) value of TenXObjects aggregated into this instance. This value commonly specifies [metric counter](https://www.baeldung.com/micrometer#2-counter) values when writing TenXSummaries to [time-series](https://doc.log10x.com/run/output/metric/) outputs.   |
| [summaryValuesHash](https://doc.log10x.com/api/js/#TenXSummary+summaryValuesHash) | Hash value of the [summaryValues](https://doc.log10x.com/api/js/#TenXSummary+summaryValues) field, providing a concise alphanumeric hash representation of the values of TenXObjects aggregated into this TenXSummary instance.                                                                        |
