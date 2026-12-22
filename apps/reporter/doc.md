---
icon: material/play-circle-outline
---

The Reporter is a read-only app that runs beside your log forwarder and receives a copy of each event. The metrics it publishes show the volume and cost of each [pattern](https://doc.log10x.com/run/initialize/message/), the set of lines one log statement writes.

An AI agent can run this install through the [MCP server](https://doc.log10x.com/apps/mcp/).

## :material-clipboard-play-outline: Setup Guide

???+ tenx-bootstrap "Step 1: Install"

    Install Log10x on your log forwarder's host:

    - :simple-linux: [Script](https://doc.log10x.com/install/singleline/ "curl https://raw.githubusercontent.com/log-10x/pipeline-releases/main/install.sh | bash -s -- --flavor runtime"){data-copy="curl https://raw.githubusercontent.com/log-10x/pipeline-releases/main/install.sh | bash -s -- --flavor runtime"} | [DEB](https://doc.log10x.com/install/linux/#ubuntu-debian) | [RPM](https://doc.log10x.com/install/linux/#red-hat-centos-7)
    - :simple-macos: [Homebrew](https://doc.log10x.com/install/macos/ "brew install log-10x/tap/log10x"){data-copy="brew install log-10x/tap/log10x"}
    - :material-microsoft-windows: [PowerShell script](https://doc.log10x.com/install/win/)
    - :simple-docker: [Docker image](https://doc.log10x.com/install/docker/): pass the `tenx run` arguments of Step 7 to `docker run --network host`

??? tenx-config "Step 2: Set Environment Variables"

    Set these in the environment of both Log10x and the forwarder:

    ```bash
    # Linux paths. Other systems: https://doc.log10x.com/install/paths/
    export TENX_MODULES=/opt/tenx-edge/lib/app/modules
    export TENX_CONFIG=/etc/tenx/config

    # Skip on the Free tier, up to 10 nodes.
    # TENX_LICENSE_FILE takes a file path instead.
    export TENX_LICENSE_KEY="$(cat license.jwt)"

    # Ports the Reporter listens on. Change one everywhere this page uses it.
    export TENX_FORWARD_INPUT_SOCKET=24224
    export TENX_LOGSTASH_INPUT_PORT=5044
    export TENX_OTEL_COLLECTOR_INPUT_PORT=4317
    export PROMETHEUS_SCRAPE_PORT=9100   # also node_exporter's default
    ```

??? tenx-forwarderinputs "Step 3: Configure Your Forwarder"

    Send the Reporter a copy of each event:

    === ":simple-fluentd: Fluentd"

        ```xml title="my-fluentd.conf"
        <match my_logs>
          @type copy
          <store>
            # Your output goes here.
            @type stdout
          </store>
          <store>
            @type forward
            <server>
              host 127.0.0.1
              port 24224
            </server>
          </store>
        </match>
        ```

    === ":simple-fluentbit: Fluent-bit"

        ```toml title="my-fluent-bit.conf"
        [OUTPUT]
            Name         forward
            Match        *
            Host         127.0.0.1
            Port         24224
        ```

    === ":simple-beats: Filebeat"

        ```yaml title="my-filebeat.yml"
        filebeat.inputs:
          - type: filestream
            id: my-filestream-id
            paths:
              - /path/to/log
            processors:
              - script:
                  lang: javascript
                  file: ${TENX_MODULES}/pipelines/run/modules/input/forwarder/filebeat/script/tenx-report.js
        ```

    === ":simple-logstash: Logstash"

        ```yaml title="pipelines.yml"
        - pipeline.id: ingest
          path.config: "/etc/logstash/conf.d/ingest.conf"
        - pipeline.id: destinations
          path.config: "/etc/logstash/conf.d/destinations.conf"
        - pipeline.id: tenx-report
          # Keeps the copies on disk while the Reporter is stopped. A full queue
          # also stops your destinations, so size it for the longest stop.
          queue.type: persisted
          queue.max_bytes: 1024mb
          path.config: "/etc/logstash/conf.d/tenx-report.conf"
        ```

        ```ruby title="ingest.conf"
        # Your inputs and filters stay here.
        output {
          pipeline { send_to => ["destinations"] }
          pipeline { send_to => ["tenx-report"] }
        }
        ```

        ```ruby title="destinations.conf"
        input { pipeline { address => "destinations" } }
        # Your outputs move here.
        ```

        ```ruby title="tenx-report.conf"
        input { pipeline { address => "tenx-report" } }
        output {
          tcp {
            host  => "127.0.0.1"
            port  => 5044
            codec => json_lines
          }
        }
        ```

    === ":simple-opentelemetry: OTel Collector"

        ```yaml title="my-otelcol.yaml"
        exporters:
          otlp/tenx:
            endpoint: 127.0.0.1:4317
            tls:
              insecure: true
            timeout: 30s
            sending_queue:
              enabled: true
              batch:
                flush_timeout: 1s
                sizer: bytes
                min_size: 1048576
                max_size: 2097152   # 2 MiB

        service:
          pipelines:
            logs:
              receivers: [filelog]                    # existing receivers
              exporters: [elasticsearch, otlp/tenx]   # existing exporters, plus otlp/tenx
        ```

    === ":simple-splunk: Splunk UF"

        Fluent Bit reads the application's logs, sends the Reporter a copy and writes them to a folder the forwarder monitors:

        ```toml title="tenx-report.conf"
        # Create /var/log/processed first.
        [SERVICE]
            Flush        1
            Log_Level    info
            storage.path /var/log/app/flb-storage

        [INPUT]
            Name         tail
            Path         /var/log/app/*.log
            DB           /var/log/app/app.log.db
            Tag          app.logs
            storage.type filesystem

        [OUTPUT]
            Name         forward
            Match        app.*
            Host         127.0.0.1
            Port         24224

        [OUTPUT]
            Name         file
            Match        *
            Path         /var/log/processed
            Format       template
            Template     {log}
        ```

        ```ini title="inputs.conf"
        # Replaces the monitor of /var/log/app.
        [monitor:///var/log/processed]
        index = main
        sourcetype = app_logs
        ```

    === ":simple-datadog: Datadog Agent"

        Use the `tenx-report.conf` of the Splunk UF tab, and point the Agent at the folder it writes:

        ```yaml title="conf.d/tenx.d/conf.yaml"
        # Replaces the Agent's entry for /var/log/app.
        logs:
          - type: file
            path: /var/log/processed/*
            service: myapp
            source: myapp
        ```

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

??? tenx-mainconfig "Step 7: Run"

    Run each command in its own terminal, in this order, with the variables of Step 2 set.

    === ":simple-fluentd: Fluentd"

        ```bash
        tenx run @apps/reporter
        fluentd -c my-fluentd.conf
        ```

    === ":simple-fluentbit: Fluent-bit"

        ```bash
        tenx run @apps/reporter
        fluent-bit -c my-fluent-bit.conf
        ```

    === ":simple-beats: Filebeat"

        ```console title="Nix/OSX"
        # Filebeat stops with the Reporter and resumes from the same position.
        $ filebeat -c my-filebeat.yml -e 2>&1 | tenx run @run/input/forwarder/filebeat @apps/reporter
        ```

        ```console title="Windows (cmd)"
        # Filebeat stops with the Reporter and resumes from the same position.
        $ filebeat -c my-filebeat.yml -e 2>&1 | "c:\program files\tenx-edge\tenx" run @run/input/forwarder/filebeat @apps/reporter
        ```

    === ":simple-logstash: Logstash"

        ```bash
        tenx run @run/input/forwarder/logstash @apps/reporter
        logstash --path.settings /etc/logstash
        ```

    === ":simple-opentelemetry: OTel Collector"

        ```bash
        tenx run @run/input/forwarder/otel-collector @apps/reporter
        otelcol-contrib --config=my-otelcol.yaml
        ```

    === ":simple-splunk: Splunk UF"

        ```bash
        tenx run @apps/reporter
        fluent-bit -c tenx-report.conf
        splunk restart
        ```

    === ":simple-datadog: Datadog Agent"

        ```bash
        tenx run @apps/reporter
        fluent-bit -c tenx-report.conf
        sudo systemctl restart datadog-agent
        ```

??? tenx-checklist "Step 8: Verify"

    Check the [log file](https://doc.log10x.com/manage/logging/) for errors, and that events are counted:

    ```bash
    grep -i error /var/log/tenx/tenx.log

    # With the Prometheus scrape of Step 6
    curl -s http://localhost:9100/metrics | grep "^emitted_events_summaryBytes_total"
    ```

??? tenx-delete "Step 9: Teardown"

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
