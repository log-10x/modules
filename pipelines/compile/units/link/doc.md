---
icon: material/merge
---

Combine symbol units into a single output symbol library file 
used by the 10x [run](https://doc.log10x.com/run/) pipeline to generate shared [TenXTemplates](https://doc.log10x.com/run/transform/) schemas for input log/trace events. 

This phase is analogous to a [linker](https://en.wikipedia.org/wiki/Linker_(computing)) that 
takes one or more object files (i.e., symbol units) generated during a compilation process and combines them into a single library file for use at run time.

### :material-zip-box-outline: Symbol Library

The library is what the [run](https://doc.log10x.com/run/) pipeline loads to recognize log events. See [how the engine uses it](https://doc.log10x.com/engine/design/#aot-compiler).

### :material-file-tree: File Structure 

Each symbol library `.10x.tar` archive file contains:
- A `.10x.json` file combining the symbol unit files generated during the [scan](https://doc.log10x.com/compile/scan/) phase.
- A manifest `.10x.json` file listing each source with the commit or digest it was built from.
- A `.10x.pb` index file for fast loading. See the [.proto IDL](https://github.com/log-10x/pipeline-extensions/blob/main/api-extensions/src/main/proto/FsSymbolUnitsIndex.proto).
