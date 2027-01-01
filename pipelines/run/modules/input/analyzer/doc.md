---
icon: material/text-search
---

Analyzer inputs read events from a log analyzer, such as Splunk or Elasticsearch, through its REST API.

The [Dev app](https://doc.log10x.com/apps/dev/) reads a recent sample of events from an analyzer and reports which ones cost the most.

### :material-toy-brick-outline: Extensibility

The [Apache Camel](https://camel.apache.org/) integration framework enables connectivity and event ingestion from 400+ data sources without requiring custom coding, using [YAML Routes](https://camel.apache.org/components/4.4.x/others/yaml-dsl.html).

For a full example of integrating a log analyzer service, see the [Datadog Logs route](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/input/analyzer/datadogLogs/route.yaml).

## :material-bug-outline: Debugging

Each route has an explicit logger that can be enabled for debugging.

| Logger Name | App/Input | Description |
|-------------|-----------|-------------|
| `splunkRoute` | [Splunk Analyzer](/run/input/analyzer/splunk/) | Splunk REST API requests/responses |
| `elasticsearchRoute` | [Elasticsearch Analyzer](/run/input/analyzer/elasticsearch/) | Elasticsearch query requests/responses |
| `cloudwatchLogsRoute` | [CloudWatch Logs Analyzer](/run/input/analyzer/cloudwatchLogs/) | AWS CloudWatch API requests/responses |
| `datadogLogsRoute` | [Datadog Logs Analyzer](/run/input/analyzer/datadogLogs/) | Datadog API requests/responses |

To enable trace-level logging for a specific route, add the logger to your `log4j2.yaml`:

=== "Splunk"

    ```yaml
    loggers:
      logger:
        - name: splunkRoute
          level: trace
    ```

=== "Elasticsearch"

    ```yaml
    loggers:
      logger:
        - name: elasticsearchRoute
          level: trace
    ```

=== "CloudWatch Logs"

    ```yaml
    loggers:
      logger:
        - name: cloudwatchLogsRoute
          level: trace
    ```

=== "Datadog Logs"

    ```yaml
    loggers:
      logger:
        - name: datadogLogsRoute
          level: trace
    ```

### :material-eye-outline: What Debug Logs Show

When trace logging is enabled, the route logs include:

- **Request headers**: authentication tokens, content types
- **Request body**: query parameters, search filters
- **Response headers**: rate limits, pagination info
- **Response body**: full API response data

Trace logging records full requests, including credentials. Turn it on for a short debugging session, keep the file private, and delete it afterwards.

??? tenx-troubleshoot "Example debug session"

    1. **Enable the logger** in `$TENX_CONFIG/log4j2.yaml`:

        ```yaml
        loggers:
          logger:
            - name: splunkRoute
              level: trace

            - name: org.apache.camel
              level: info

          root:
            level: info
        ```

    2. **Run the app** and check the log file:

        ```bash
        tail -f /var/log/tenx/tenx.log | grep -i splunk
        ```

    3. **Look for error patterns**:

        ```
        # Authentication errors
        [TRACE] splunkRoute - Response: {"messages":[{"type":"ERROR","text":"Unauthorized"}]}

        # Connection errors
        [ERROR] org.apache.camel - Failed to connect to splunk.example.com:8089

        # Query errors
        [TRACE] splunkRoute - Response: {"messages":[{"type":"FATAL","text":"Search query is malformed"}]}
        ```
