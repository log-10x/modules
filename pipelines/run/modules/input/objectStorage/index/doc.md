---
icon: material/target
---

Indexes each log file uploaded to object storage, such as an S3 bucket, so that [queries](https://doc.log10x.com/run/input/objectStorage/query) find events without reading whole files. The index records which events each file holds and when, so a query reads only the matching byte ranges.

<a id="workflow"></a>

Indexing starts when a file is uploaded and runs once per file.

<a id="tenxtemplate-filters"></a>

## :material-filter-variant: How a file is indexed

```mermaid
graph LR
    A["📥 Log File Upload<br/>(S3/Azure/GCP)"] --> B["Read Events<br/>Stream"]
    B --> C["Transform to<br/>TenXObjects"]
    C --> D["⚙️ Process<br/>Each Object"]

    D --> E["Extract Variables<br/>& Template"]
    E --> F["Map to<br/>Time Window"]
    F --> G{"Filter Size<br/>< 1024 bytes?"}
    
    G -->|Yes| H["Append to<br/>Current Filter"]
    G -->|No| I["Write Filter<br/>to Index"]
    
    H --> J{"More<br/>Events?"}
    I --> K["Create New<br/>Filter"]
    K --> J
    
    J -->|Yes| D
    J -->|No| L["✅ Index Objects<br/>Ready for Query"]
    
    E --> M["Write Template<br/>(if new)"]
    M --> L
    
    classDef input fill:#2563eb88,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef processing fill:#05966988,stroke:#047857,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef output fill:#dc262688,stroke:#b91c1c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef decision fill:#7c3aed88,stroke:#6d28d9,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef result fill:#ea580c88,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    
    class A,B,C input
    class D,E,F processing
    class G,J decision
    class H,I,K,M output
    class L result

```

<div class="diagram-controls">
    <button class="md-button md-button--primary enlarge-diagram" onclick="enlargeDiagram(this)" data-tooltip="Click to enlarge diagram">
        <span class="twemoji">
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="16" height="16">
                <path d="M10 2c4.42 0 8 3.58 8 8 0 1.85-.63 3.55-1.69 4.9L20.59 19l-1.41 1.41-4.09-4.09A7.84 7.84 0 0 1 10 18c-4.42 0-8-3.58-8-8s3.58-8 8-8m0 2a6 6 0 1 0 0 12 6 6 0 0 0 0-12m1 3h2v2h-2V7m-4 0h2v2H7V7m2 4h2v2H9v-2Z"/>
            </svg>
        </span>
        Enlarge Diagram
    </button>
</div>
<!-- Mermaid enhanced diagram functionality loaded via external files -->

<a id="accuracy"></a>
<a id="compute-resources"></a>

## :material-server-outline: Sizing

| Resource | Default |
|----------|---------|
| Pod | 1 CPU and 2 GB of memory, as the [deployment guide](https://doc.log10x.com/apps/retriever/deploy/#step-4-configure-application) sets |
| Replicas | 2 to 10, by queue depth |
| Throughput | About 10 to 50 GB a day per pod, depending on event size |
| Layout | One cluster of pods for all roles below 100 GB a day; separate index, query and stream pods above 500 GB a day |

<a id="scaling"></a>

When files arrive faster than the pods index them, they wait in the queue and Kubernetes adds pods. Files without an index stay queryable through a full scan.

<a id="cost"></a>

Indexing costs the pods that run it, the index storage (about 1 to 5% of the data) and the queue messages.
