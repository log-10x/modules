---
icon: material/select-group
---

Joins the lines of a stack trace or other multi-line event into one event, so it is counted, filtered and compacted as one. The [group](https://doc.log10x.com/run/transform/group/) page explains how a group ends.

<a id="group-heads"></a>

## :material-cogs: Where an event starts

A line starts a new event when one of these is true:

1. **Timestamp:** the line has one.
2. **Severity level:** the line has one, and is not a single `name=value` pair such as `Type=Warning`.
3. **Group indicator:** the line starts with one of the [groupIndicators](#groupindicators).

Every other line joins the event above it.

A line whose label is in [groupChildLabels](#groupchildlabels) also joins the event above it. PostgreSQL's `DETAIL`, `HINT`, `CONTEXT` and `STATEMENT` lines join the `ERROR` line above them as one event.

## Default configuration

The shipped [groupIndicators](#groupindicators) cover private IP addresses (`192.`), HTTP methods (`GET `), system logs (`kernel:`), stack traces (`Traceback `) and colored lines from Rust tracing. Edit the list to match other formats.
