---
icon: material/cogs
---

The `compile` pipeline scans source code and binaries and builds a [symbol library](https://doc.log10x.com/compile/link/#symbol-library), which the [run](https://doc.log10x.com/run/) pipeline uses to recognize log events. Launch it with the [compiler app](https://doc.log10x.com/apps/compiler/).

The engine includes a [default library](https://doc.log10x.com/compile/pull/#default-symbols), so running the compiler is optional. Run it on your own repositories to improve grouping and volume reduction for your own code.

## :material-cog-transfer-outline: Workflow

This pipeline chains together the following key [units](https://doc.log10x.com/engine/pipeline/#units):

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 14px;'>📥 Pull</div><div style='font-size: 10px; text-align: center;'>Fetch Sources</div>"] --> B["<div style='font-size: 14px;'>🔍 Scan</div><div style='font-size: 10px; text-align: center;'>Extract Symbols</div>"]
    B --> C["<div style='font-size: 14px;'>🔗 Link</div><div style='font-size: 10px; text-align: center;'>Build Library</div>"]
    C --> D["<div style='font-size: 14px;'>📤 Push</div><div style='font-size: 10px; text-align: center;'>Commit Output</div>"]
    
    classDef pull fill:#2563eb88,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef scan fill:#059669,stroke:#047857,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef link fill:#ea580c88,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef push fill:#16a34a88,stroke:#15803d,color:#ffffff,stroke-width:2px,rx:8,ry:8
    
    class A pull
    class B scan
    class C link
    class D push
```

</div>

<div class="grid cards" markdown>

-   :material-source-pull:{ .lg .middle } __Pull__
  
    ---
  
    [Pull](https://doc.log10x.com/compile/pull/) input files from local disk and remote repos, and symbol files from earlier runs. Files whose checksum is unchanged are skipped.

-   :material-file-code-outline:{ .lg .middle } __Scan__
  
    ---
  
    [Scan](https://doc.log10x.com/compile/scan/) input files in an array of programming languages, text, and binary formats to produce symbol unit files.

-   :material-merge:{ .lg .middle } __Link__
  
    ---
  
    [Link](https://doc.log10x.com/compile/link/) symbol unit files into a symbol library artifact for runtime use.

-   :material-source-commit:{ .lg .middle } __Push__
  
    ---
  
    [Push](https://doc.log10x.com/compile/push/) output files to GitHub for use by subsequent _run_ and _compile_ pipelines.

</div>
