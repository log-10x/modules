---
icon: material/play-circle-outline
---

The Receiver runs beside your log forwarder on each host and caps the volume of each [pattern](https://doc.log10x.com/run/initialize/message/), the set of lines one log statement writes. Each service sets the cap for its patterns and the action for lines over it.

An AI agent can run this install through the [MCP server](https://doc.log10x.com/apps/mcp/).

| Action | Lines over the cap |
|--------|--------------------|
| pass | Forwarded unchanged (default) |
| sample | Marked `sample` for the forwarder or destination to act on |
| compact | Forwarded in a shorter form that expands at search time |
| tier_down | Tagged for a cheaper storage tier, such as Datadog Flex, CloudWatch Infrequent Access or Azure Monitor Basic |
| offload | Sent to your own S3 or S3-compatible bucket |
| drop | Removed |

Read-only mode leaves every line as is and publishes volume and cost per pattern.

<h3 id="compact">Compact action</h3>

Compact works on Splunk for events up to 256 KB, and on self-hosted Elasticsearch 8.17.0 and OpenSearch 2.19.0. Install the [Splunk](compact/splunk.md) app or the [Elasticsearch](compact/elasticsearch.md) plugin first. For other destinations, choose tier_down, offload or drop.

## :material-clipboard-play-outline: Setup Guide

???+ tenx-bootstrap "Step 1: Install"

    Install Log10x on your log forwarder's host:

    - :simple-linux: [Script](https://doc.log10x.com/install/singleline/ "curl https://raw.githubusercontent.com/log-10x/pipeline-releases/main/install.sh | bash -s -- --flavor runtime"){data-copy="curl https://raw.githubusercontent.com/log-10x/pipeline-releases/main/install.sh | bash -s -- --flavor runtime"} | [DEB](https://doc.log10x.com/install/linux/#ubuntu-debian) | [RPM](https://doc.log10x.com/install/linux/#red-hat-centos-7)
    - :simple-macos: [Homebrew](https://doc.log10x.com/install/macos/ "brew install log-10x/tap/log10x"){data-copy="brew install log-10x/tap/log10x"}
    - :material-microsoft-windows: [PowerShell script](https://doc.log10x.com/install/win/)
    - :simple-docker: [Docker image](https://doc.log10x.com/install/docker/)

??? tenx-config "Step 2: Set Environment Variables"

    Set these in the environment of both Log10x and the forwarder:

    ```bash
    # Linux paths. Other systems: https://doc.log10x.com/install/paths/
    export TENX_MODULES=/opt/tenx-edge/lib/app/modules
    export TENX_CONFIG=/etc/tenx/config

    # Skip on the Free tier, up to 10 nodes.
    # TENX_LICENSE_FILE takes a file path instead.
    export TENX_LICENSE_KEY="$(cat license.jwt)"

    # Fluent Bit needs this to start, also in the Splunk UF and Datadog Agent tabs.
    export CLUSTER_NAME=my-cluster
    ```

??? tenx-forwarderinputs "Step 3: Configure Your Forwarder"

    Set the multiline pattern in your tab to match the first line of your events.

    === ":simple-fluentd: Fluentd"

        ```bash
        cp $TENX_MODULES/pipelines/run/modules/input/forwarder/fluentd/conf/tenx-sidecar.conf /etc/fluent/
        ```

        In the copy, replace the example `<source>` and the `stdout` output:

        ```xml title="tenx-sidecar.conf"
        <source>
          @type tail
          path /var/log/app.log
          pos_file /var/log/td-agent/app.log.pos
          tag app.logs
          @label @INGEST          # sends the source to Log10x
          multiline_flush_interval 1s
          <parse>
            @type multiline
            format_firstline /^\d{4}-\d{2}-\d{2}/
            format1 /^(?<log>.*)/
          </parse>
        </source>

        <label @OUTPUT>
          <match **>
            @type your_output_plugin
          </match>
        </label>
        ```

    === ":simple-fluentbit: Fluent-bit"

        ```bash
        cp $TENX_MODULES/pipelines/run/modules/input/forwarder/fluentbit/conf/tenx-sidecar.conf /etc/fluent-bit/
        ```

        In the copy, set `Parsers_File`, and replace the `dummy` input and the `stdout` output:

        ```toml title="tenx-sidecar.conf"
        [SERVICE]
            Parsers_File ${TENX_MODULES}/pipelines/run/modules/input/forwarder/fluentbit/conf/parsers_multiline.conf

        # Start each source tag with `app.`
        [INPUT]
            Name             tail
            Path             /var/log/app.log
            DB               /var/log/app.log.db
            Tag              app.logs
            multiline.parser event_start

        # Events return from Log10x with the tag prefix `tenx.`
        [OUTPUT]
            Name         your_output_plugin
            Match        tenx.*
        ```

    === ":simple-beats: Filebeat"

        ```yaml title="my-filebeat.yml"
        # Receives the processed events. On Windows, use tenxWin.yml.
        filebeat.config.inputs:
          enabled: true
          path: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/conf/tenxNix.yml

        filebeat.inputs:
          - type: filestream
            id: my-filestream-id
            paths:
              - /path/to/log
            parsers:
              - multiline:
                  type: pattern
                  pattern: '^\d{4}-\d{2}-\d{2}'
                  negate: true
                  match: after
            processors:
              - script:
                  lang: javascript
                  file: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/script/tenx-receive.js
        ```

    === ":simple-logstash: Logstash"

        ```bash
        cp $TENX_MODULES/pipelines/run/modules/input/forwarder/logstash/conf/tenx-*.conf /etc/logstash/conf.d/
        ```

        ```yaml title="pipelines.yml"
        - pipeline.id: ingest
          path.config: "/etc/logstash/conf.d/tenx-ingest.conf"
        - pipeline.id: destinations
          path.config: "/etc/logstash/conf.d/tenx-destinations.conf"
        ```

        In the copies, replace the `file` input of `tenx-ingest.conf` and the `stdout` output of `tenx-destinations.conf`:

        ```ruby title="tenx-ingest.conf"
        input {
          file {
            path => "/var/log/app.log"
            codec => multiline {
              pattern => "^\d{4}-\d{2}-\d{2}"
              negate => true
              what => "previous"
              auto_flush_interval => 1
            }
          }
        }
        ```

    === ":simple-opentelemetry: OTel Collector"

        ```bash
        cp $TENX_MODULES/pipelines/run/modules/input/forwarder/otel-collector/conf/tenx-sidecar.yaml /etc/otelcol-contrib/
        mkdir -p /var/lib/otelcol/file_storage   # file positions and queue
        ```

        In the copy, replace the `filelog` receiver and the `debug` exporter:

        ```yaml title="tenx-sidecar.yaml"
        receivers:
          filelog:
            include: [/var/log/app.log]
            storage: file_storage
            multiline:
              line_start_pattern: '^\d{4}-\d{2}-\d{2}'

        # Enrichment processors go on the `logs/to-tenx` pipeline,
        # and destination exporters on `logs/from-tenx`.
        ```

    === ":simple-vector: Vector"

        ```bash
        cp $TENX_MODULES/pipelines/run/modules/input/forwarder/vector/conf/tenx-sidecar.yaml /etc/vector/
        ```

        In the copy, replace the `app_logs` source and the `destinations` sink:

        ```yaml title="tenx-sidecar.yaml"
        sources:
          app_logs:
            type: file
            include: [/var/log/app.log]
            read_from: end
            multiline:
              start_pattern: '^\d{4}-\d{2}-\d{2}'
              condition_pattern: '^\d{4}-\d{2}-\d{2}'
              mode: halt_before
              timeout_ms: 1000

        # Keep `inputs: [tenx_out]` on your own sinks.
        # Read-only mode: add only `ingest`, fed by your source, and `tenx_in`
        # to your own config.
        ```

    === ":simple-splunk: Splunk UF"

        Follow the Fluent-bit tab with this output, and monitor the file it writes:

        ```toml title="tenx-sidecar.conf"
        # Fluent Bit reads the application's logs in place of the forwarder.
        # Create /var/log/processed first. The file is named after the tag.
        [OUTPUT]
            Name         file
            Match        tenx.app.logs
            Path         /var/log/processed
            Format       template
            Template     {log}
        ```

        ```ini title="inputs.conf"
        # Replaces the monitor of /var/log/app.log.
        # For compact events: https://doc.log10x.com/run/input/forwarder/splunkUF/
        [monitor:///var/log/processed/tenx.app.logs]
        index = main
        sourcetype = app_logs
        ```

    === ":simple-datadog: Datadog Agent"

        Follow the Fluent-bit tab with this output, and point the Agent at its file:

        ```toml title="tenx-sidecar.conf"
        # Create /var/log/processed first. Each event is one JSON line.
        [OUTPUT]
            Name         file
            Match        tenx.*
            Path         /var/log/processed
            Format       plain
        ```

        ```yaml title="conf.d/tenx.d/conf.yaml"
        # Replaces the Agent's entry for /var/log/app.log.
        logs:
          - type: file
            path: /var/log/processed/tenx.app.*
            service: myapp
            source: myapp
        ```

    === ":material-eye-outline: Read-only"

        Use your forwarder's tab in Step 3 of the [Reporter](https://doc.log10x.com/apps/reporter/run/). For Vector, use the Vector tab here.

??? tenx-symbols "Step 4: Symbol Library (optional)"

    Log10x ships a default [symbol library](https://doc.log10x.com/compile/link/#symbol-library), the message text found in source code. To add your own, copy it to `$TENX_SYMBOLS_PATH` or add its folder in the [symbol config](#symbols).

??? tenx-initializers "Step 5: Enrichments (optional)"

    Severity, HTTP code and Kubernetes fields are on by default. Uncomment `geoIP` in the [app config](#mainconfig), and edit each enrichment under [initializers](#initializers).

??? tenx-metricoutputs "Step 6: Metrics Output"

    Uncomment one output in the [app config](#mainconfig), then set its connection under [metric outputs](#metricOutputs):

    ```yaml title="config.yaml"
    include:
      # or push-gateway, remote-write, cloudwatch, datadog, elastic, log
      - run/output/metric/prometheus/scrape
    ```

??? tenx-receivers "Step 7: Caps and Actions"

    === ":material-percent: Capped"

        ```bash
        mkdir -p $TENX_CONFIG/data/caps

        # Bytes each pattern may send per node in a 4-minute window.
        # With no cap set, every line is forwarded.
        # A service is a Kubernetes container name; `*` covers all others.
        # Outside Kubernetes, only the `*` row applies.
        cat > $TENX_CONFIG/data/caps/caps.csv <<'EOF'
        container,cap
        checkout,20971520
        *,10485760
        EOF

        # Each pattern always sends its first 5 lines per window, and up to 50 more
        # if they are ERROR, CRITICAL or FATAL. Other lines over the cap take the action.
        cat > $TENX_CONFIG/data/caps/actions.csv <<'EOF'
        container,action
        checkout,compact
        *,pass
        EOF

        export CAP_LOOKUP_FILE=$TENX_CONFIG/data/caps/caps.csv
        export ACTION_LOOKUP_FILE=$TENX_CONFIG/data/caps/actions.csv

        # To mute one pattern: https://doc.log10x.com/run/receive/rate/#protection-list
        ```

    === ":material-arrow-decision: Routes"

        With `outputSoftDrop true` (Step 9), lines return with their action in the `routeState` field. In the forwarder, send `offload` to your bucket and `tier_down` to the cheaper tier, and discard `drop`.

    === ":material-eye-outline: Read-only"

        In Step 9, replace `groupJoinLines false` with `receiverReadOnly true` and start the forwarder with the config from Step 3.

<span id="pair-with-retriever"></span>
??? tenx-integration "Step 8: Pair with Retriever (optional)"

    Copy every event to S3 ahead of the Receiver, and search it with the [Retriever](https://doc.log10x.com/apps/retriever/):

    === ":simple-fluentbit: Fluent-bit"

        ```toml title="tenx-sidecar.conf"
        # Add beside the `forward` output, also on Splunk UF and Datadog Agent hosts.
        [FILTER]
            Name            rewrite_tag
            Match           app.*
            Rule            $log .+ s3.$TAG true

        [OUTPUT]
            Name            s3
            Match           s3.*
            bucket          your-archive-bucket
            region          us-east-1
            total_file_size 50M
            upload_timeout  60s
        ```

    === ":simple-fluentd: Fluentd"

        ```xml title="tenx-sidecar.conf"
        # Replaces the <match **> in the @INGEST label.
        <match **>
          @type copy
          <store>
            @type s3
            s3_bucket your-archive-bucket
            s3_region us-east-1
            path logs/
            <buffer time>
              timekey 3600
              timekey_wait 10m
            </buffer>
          </store>
          <store>
            @type forward
            # ... the settings of the <match **> it replaces
          </store>
        </match>
        ```

    === ":simple-opentelemetry: OTel Collector"

        ```yaml title="tenx-sidecar.yaml"
        exporters:
          awss3:
            s3uploader:
              region: us-east-1
              s3_bucket: your-archive-bucket

        service:
          pipelines:
            logs/to-tenx:
              receivers: [filelog]   # keep your processors
              exporters: [awss3, otlp/tenx]
        ```

    === ":simple-logstash: Logstash"

        ```ruby title="tenx-ingest.conf"
        output {
          # Add beside the `tcp` output.
          s3 {
            bucket => "your-archive-bucket"
            region => "us-east-1"
            size_file => 52428800
            time_file => 60   # minutes
          }
        }
        ```

??? tenx-mainconfig "Step 9: Run"

    Run each command in its own terminal, in this order, with the variables of Steps 2 and 7 set.

    === ":simple-fluentd: Fluentd"

        ```bash
        tenx run @run/input/forwarder/fluentd @apps/receiver groupJoinLines false
        fluentd -c /etc/fluent/tenx-sidecar.conf
        ```

    === ":simple-fluentbit: Fluent-bit"

        ```bash
        tenx run @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false
        fluent-bit -c /etc/fluent-bit/tenx-sidecar.conf
        ```

    === ":simple-beats: Filebeat"

        ```console title="Nix/OSX"
        $ filebeat -c my-filebeat.yml -e 2>&1 | tenx run @run/input/forwarder/filebeat @apps/receiver groupJoinLines false
        ```

        ```console title="Windows (cmd)"
        $ filebeat -c my-filebeat.yml -e 2>&1 | "c:\program files\tenx-edge\tenx" run @run/input/forwarder/filebeat @apps/receiver groupJoinLines false
        ```

    === ":simple-logstash: Logstash"

        ```bash
        logstash --path.settings /etc/logstash
        tenx run @run/input/forwarder/logstash @apps/receiver groupJoinLines false
        ```

    === ":simple-opentelemetry: OTel Collector"

        ```bash
        tenx run @run/input/forwarder/otel-collector @apps/receiver groupJoinLines false
        otelcol-contrib --config=/etc/otelcol-contrib/tenx-sidecar.yaml --feature-gates=stanza.synchronousLogEmitter
        ```

    === ":simple-vector: Vector"

        ```bash
        tenx run @run/input/forwarder/vector @apps/receiver groupJoinLines false
        vector --config /etc/vector/tenx-sidecar.yaml
        ```

    === ":simple-splunk: Splunk UF"

        ```bash
        tenx run @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false
        fluent-bit -c /etc/fluent-bit/tenx-sidecar.conf
        splunk restart
        ```

    === ":simple-datadog: Datadog Agent"

        ```bash
        tenx run @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false
        fluent-bit -c /etc/fluent-bit/tenx-sidecar.conf
        sudo systemctl restart datadog-agent
        ```

    ```bash title="Compact, sample, tier_down or offload"
    # End the tenx command with outputSoftDrop true. Fluent-bit example:
    tenx run @run/input/forwarder/fluentbit @apps/receiver groupJoinLines false outputSoftDrop true
    ```

??? tenx-checklist "Step 10: Verify"

    Check the [log file](https://doc.log10x.com/manage/logging/) for errors, and that events are counted:

    ```bash
    grep -i error /var/log/tenx/tenx.log

    # With the Prometheus scrape of Step 6. If node_exporter uses port 9100,
    # set PROMETHEUS_SCRAPE_PORT in Step 2.
    curl -s http://localhost:9100/metrics | grep "^all_events_summaryBytes_total"
    ```

??? tenx-delete "Step 11: Teardown"

    Restore the forwarder's configuration, then uninstall Log10x:

    === ":simple-macos: Homebrew"

        ```bash
        brew uninstall log10x
        ```

    === ":simple-linux: Linux"

        ```bash
        # Script install
        sudo rm -rf /opt/tenx-edge /etc/tenx /etc/profile.d/tenx.sh

        # DEB install
        sudo apt-get remove tenx-edge

        # RPM install
        sudo yum remove tenx-edge
        ```

    === ":material-microsoft-windows: Windows"

        Uninstall from **Settings > Apps > Installed apps**.

    === ":simple-docker: Docker"

        ```bash
        docker rmi log10x/pipeline-10x:1.1.183
        ```
