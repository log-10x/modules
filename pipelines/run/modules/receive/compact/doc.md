---
icon: material/tune-variant
---

Compact specific patterns' events into a template+values tuple, without redeploying the engine.

The compact receiver decides for each event whether to write its compact form, which is smaller where the destination supports it, or its full text. The decision is keyed by pattern identity, the same `message_pattern` value the [Reporter](https://doc.log10x.com/apps/reporter/) attributes cost to.

## Per-pattern caps

A cap file declares, for each pattern, whether its events are compacted or preserved. Patterns not listed fall back to `compactReceiverDefault`:

```csv title="compact-cap.csv"
pattern_hash,value
payment_retry_gateway_timeout,true:1745856000:OPS-5123 spike
auth_audit_trail,false:1745856000:compliance keep verbose
```

- The first row is a header.
- The key is the value of the fields in `compactReceiverFieldNames`. The shipped configuration uses `message_pattern`.
- `true` compacts the pattern, and `false` keeps its full text.
- An expiry date in Unix seconds and a reason can follow, as in the example. The reason holds no commas.
- After the expiry date, the pattern falls back to the default.

The file reloads when it changes, after the next poll of the repository. On Kubernetes, deliver it with the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/), which reloads it on each ConfigMap edit.

## Default policy

`compactReceiverDefault` decides when no entry in the file matches and `receiverOptimize` is off:

- **`false`**, the default, keeps full text. Entries opt specific patterns into compaction.
- **`true`** compacts. Entries opt specific patterns out, such as audit patterns that must stay readable.

A change to this value takes effect when the pods restart.

## Wiring

```yaml
compactReceiver:
  fieldNames: [message_pattern]      # the key of the file
  default: false                     # when no entry matches
  lookup:
    file: $=path("data/caps") + "/compact-cap.csv"
```

Set `lookup.file` to use the file. Without it, `receiverOptimize` applies to every event. Set these values in this file; they take precedence over environment variables.
