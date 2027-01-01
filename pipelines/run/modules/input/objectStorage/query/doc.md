---
icon: octicons/filter-24
---

Searches log files in object storage, such as an S3 bucket, and returns the matching events. The files stay where they are. An [index](https://doc.log10x.com/run/input/objectStorage/index) tells the query which parts to read.

## :material-magnify: Example

This query finds the errors of `checkout` in the last hour:

```yaml title="config.yaml"
query:
  - name: checkout-errors
    readContainer: <bucket with the log files>
    indexContainer: <bucket with the index>
    target: checkout
    from: now("-1h")
    to: now()
    search: severity_level == "ERROR"
    writeResults: true
```

The matching events go to the outputs of the pipeline, such as a log analyzer or a metric store. With `writeResults`, they are also saved to object storage.

Run queries on a schedule, such as a Kubernetes CronJob, or through the [REST API](https://doc.log10x.com/api/launch/#quarkus).

| Option | What it selects |
|--------|-----------------|
| [`queryTarget`](#querytarget) | The app or service whose events to search |
| [`queryFrom`](#queryfrom), [`queryTo`](#queryto) | The time range |
| [`querySearch`](#querysearch) | The search terms, checked against the index |
| [`queryFilters`](#queryfilters) | JavaScript conditions, checked on each event |

<a id="performance"></a>

## :material-speedometer: Parallel workers

Scan workers read the index, and stream workers read the events. Three options set how many run:

| Option | What it sets | Shipped value |
|--------|--------------|---------------|
| [`queryScanFunctionParallelTimeslice`](#queryscanfunctionparalleltimeslice) | The time range of one scan worker. Shorter timeslices run more workers in parallel | `1m` |
| [`queryScanFunctionParallelMaxInstances`](#queryscanfunctionparallelmaxinstances) | The most scan workers | 100 |
| [`queryStreamFunctionParallelObjects`](#querystreamfunctionparallelobjects) | The most byte ranges one stream worker reads | 100 |

A narrow [time range](#queryfrom) and a service name in the search make a query faster. Set [limits](#querylimitprocessingtime) on its time and result size.

## :material-floor-plan: Architecture

```mermaid
graph TD
    Client["🔍 Query Request<br/>API /search"] --> S3["☁️ S3 Object Storage<br/>Log Files + Bloom Filters"]
    
    S3 --> ScanLayer
    
    subgraph ScanLayer["⚡ Parallel Scan Functions<br/> "]
        Scan1["Scan #1<br/>Time: 00:00-05:00<br/>• Filter prefix<br/>• Test Bloom filters<br/>• Find byte ranges"]
        Scan2["Scan #2<br/>Time: 05:00-10:00<br/>• Filter prefix<br/>• Test Bloom filters<br/>• Find byte ranges"]
        Scan3["Scan #3<br/>Time: 10:00-15:00<br/>• Filter prefix<br/>• Test Bloom filters<br/>• Find byte ranges"]
        ScanN["Scan #N<br/>Time: N+5:00<br/>• Filter prefix<br/>• Test Bloom filters<br/>• Find byte ranges"]
    end
    
    ScanLayer --> StreamLayer
    
    subgraph StreamLayer["🌊 Parallel Stream Functions<br/> "]
        Stream1["Stream #1<br/>• Fetch ranges<br/>• Parse logs<br/>• Create TenXObjects<br/>• Filter & enrich"]
        Stream2["Stream #2<br/>• Fetch ranges<br/>• Parse logs<br/>• Create TenXObjects<br/>• Filter & enrich"]
        Stream3["Stream #3<br/>• Fetch ranges<br/>• Parse logs<br/>• Create TenXObjects<br/>• Filter & enrich"]
        StreamM["Stream #M<br/>• Fetch ranges<br/>• Parse logs<br/>• Create TenXObjects<br/>• Filter & enrich"]
    end
    
    StreamLayer --> OutputLayer
    
    subgraph OutputLayer["📊 Output Targets<br/> "]
        Elastic["Elasticsearch<br/>Events & Logs"]
        Prometheus["Prometheus<br/>Metrics & Gauges"]
        Datadog["Datadog<br/>Custom Metrics"]
        Splunk["Splunk<br/>Search Indexes"]
    end
    
    %% Elegant dark theme styling
    classDef default fill:#2d3748,stroke:#4a5568,stroke-width:2px,color:#e2e8f0
    classDef client fill:#2b6cb0,stroke:#3182ce,stroke-width:2px,color:#ffffff
    classDef storage fill:#d69e2e,stroke:#ed8936,stroke-width:2px,color:#ffffff
    classDef scan fill:#38a169,stroke:#48bb78,stroke-width:2px,color:#ffffff
    classDef stream fill:#d53f8c,stroke:#ed64a6,stroke-width:2px,color:#ffffff
    classDef output fill:#805ad5,stroke:#9f7aea,stroke-width:2px,color:#ffffff
    
    class Client client
    class S3 storage
    class Scan1,Scan2,Scan3,ScanN scan
    class Stream1,Stream2,Stream3,StreamM stream
    class Elastic,Prometheus,Datadog,Splunk output
```

<a id="scan"></a>

**Scan** workers read the index for files that match the service, the time range and the search terms.

<a id="stream"></a>

**Stream** workers read the matching parts of those files, filter the events and write them to the outputs.
