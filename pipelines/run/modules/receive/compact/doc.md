---
icon: material/tune-variant
---

Choose which events are stored compact and which keep their full text. A compact event holds the event's values and the id of its template, so it takes less space where the destination can expand it.

## Choose the services

- To compact every event, run the Receiver with `receiverOptimize true`.
- To compact chosen services, set `outputSoftDrop` to `true` and give each one the action `compact` in the [action file](https://doc.log10x.com/run/receive/rate/#actions).

## Keep some events as full text

A CSV file lists the exceptions, such as audit events that stay readable in the destination:

```csv title="compact-cap.csv"
pattern_hash,value
auth_audit_trail,false:1745856000:compliance keep verbose
```

- The first row is a header.
- The key is the value of the fields in `compactReceiverFieldNames`. The shipped configuration uses the name the [Reporter](https://doc.log10x.com/apps/reporter/) shows, `message_pattern`.
- `false` keeps full text, and `true` compacts.
- An expiry date in Unix seconds and a reason can follow, as in the example. The reason holds no commas.

The file reloads when it changes, within about 10 seconds of a merged pull request. On Kubernetes, deliver it with the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/), which reloads it on each ConfigMap edit.

## Default policy

`compactReceiverDefault` decides for events the file does not list, when `receiverOptimize` is off:

- **`false`**, the default, keeps their full text.
- **`true`** compacts them.

A change to this value takes effect when the pods restart.

## Wiring

```yaml
compactReceiver:
  fieldNames: [message_pattern]      # the key of the file
  default: false                     # for events the file does not list
  lookup:
    file: $=path("data/caps") + "/compact-cap.csv"
```

Set `lookup.file` to use the file. Without it, `receiverOptimize` applies to every event. Set these values in this file; they take precedence over environment variables.
