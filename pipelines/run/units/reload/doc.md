---
icon: material/file-refresh-outline
---

Applies changes to lookup and symbol files while the engine runs. With `reloadRestartPipeline` on, a changed configuration file restarts the pipeline.

- Pull the files from [GitHub](https://doc.log10x.com/config/github).
- On Kubernetes, use the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/), which writes each ConfigMap change to a file the engine watches.

With the macro, a commit reaches every pod within 30 seconds by default.
