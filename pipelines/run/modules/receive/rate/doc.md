---
icon: material/progress-check
---

Set a budget for each service's logs. Lines above it take the action chosen for that service: offload, tier down, compact, sample or drop. Error lines keep a guaranteed count.

Here a service is a Kubernetes container. The budget applies on the forwarder, before the destination bills the volume, and nothing is limited until a cap is set.

## Example

Two files set the budget of the service `checkout` and the action for the lines above it:

```csv title="caps.csv"
container,cap
checkout,10485760
```

```csv title="actions.csv"
container,action
checkout,offload
```

Each [pattern](https://doc.log10x.com/run/initialize/message/) in `checkout` passes 10 MB in a four-minute window. Its lines above that go to the company's own S3 bucket. The next window starts a new budget.

The Log10x MCP server writes both files from a budget, with `log10x_setup_recurring` or `log10x_configure_engine`.

## Policy files

Each file is a CSV with a header row. In each row, `*` in place of a name covers every service without a row of its own.

| File | Row | What it sets |
|------|-----|--------------|
| Caps, [`rateReceiverCapLookupFile`](#ratereceivercaplookupfile) | `<container>,<cap>` | The most one pattern of the service passes in a window |
| Totals, [`rateReceiverTotalLookupFile`](#ratereceivertotallookupfile) | `<container>,<total>` | The most the whole service passes in a window on one node |
| Actions, [`rateReceiverActionLookupFile`](#ratereceiveractionlookupfile) | `<container>,<action>` | What happens to the lines above the cap or the total |
| Mutes, [`rateReceiverLookupFile`](#ratereceiverlookupfile) | `<pattern>,<share to keep>:<expiry>` | A pattern that follows this row in place of the cap |

Each entry can carry an expiry date, in Unix seconds, and a reason: `checkout,10485760:1830297600:sale week`.

Files reload when they change. Deliver them from [GitHub](https://doc.log10x.com/config/github/#config), or from a ConfigMap with the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/).

<a id="per-container-caps"></a>

### Caps

A service with no row takes the `*` row, then the fleet-wide `absoluteCap`. A cap of `0` exempts the service. `unit` counts `bytes`, or `events` for destinations that bill per event, such as Datadog.

Windows are four minutes long and start on the clock, so all nodes share them.

<a id="service-totals"></a>

### Totals

- **Largest first.** When a service passes its total, its largest patterns are limited first and its small ones keep passing.
- **Hard limit.** Once the service has passed its total, its further lines take its action.

A total applies to a service with a cap, on each node. `log10x_setup_recurring` divides a fleet budget across the nodes.

### Actions

The action is one of `pass`, `offload`, `tier_down`, `compact`, `sample` or `drop`, and applies to every line of the service above its budget. A service with no row takes `defaultAction`, `pass` unless set.

Log10x writes the action on the event as `routeState`, and the forwarder routes on it.

<a id="protection-list"></a>

### Mutes

A mute row keeps a share of one pattern: `1` keeps every line, and `0` keeps only the guaranteed error lines. Every other pattern follows its service's cap.

<a id="error-class-lines"></a>

## What always passes

- Each pattern keeps 5 sample lines in a window, up to 50 more per service above the total.
- ERROR, CRITICAL and FATAL lines keep 50 per pattern in every window, released evenly through it, up to 500 more per service above the total.

Keep `severityFloors` in the config; the engine does not start without it. It sets the share of each other level kept at random above the cap.

## Warmup

`warmupMs` leaves a service without a limit for that long after the engine first sees its events. Use it for services with a long start. The warmup starts again when the engine restarts.

## Containers

The service name comes from `containerField`, the Kubernetes container name by default. All replicas of a service share the name, and a sidecar has its own. Use `container`, never `pod`.

Events with no container name share one budget per node for each pattern.

## Savings

Log10x counts every event by pattern and container before and after the budget applies. The saving is the difference between the two.

## Config-version stamp

`configGeneration.file` labels one metric with the version of the policy the engine loaded, so the MCP can confirm a change is live.

## Wiring

Change these keys in the shipped `config.yaml` and keep the rest.

```yaml
rateReceiver:
  containerField: container  # the service name
  unit: bytes                # or events
  absoluteCap: 10485760      # 10 MB per pattern for services with no row; 0 = no cap
  capLookup:
    file: $=path("data/caps") + "/caps.csv"
  actionLookupFile: $=path("data/caps") + "/actions.csv"
  totalLookupFile: $=path("data/caps") + "/totals.csv"
```

Set these values in this file. They take precedence over environment variables.
