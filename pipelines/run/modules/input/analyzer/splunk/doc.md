---
icon: simple/splunk
---

Reads a recent sample of events from Splunk Enterprise or Splunk Cloud, so the [Dev app](https://doc.log10x.com/apps/dev/) can report which ones cost the most.

Each input names one Splunk deployment and the query to run: the time range, the order of events, and the page size of each request.

## Architecture

The Splunk input module uses [Apache Camel](https://camel.apache.org/) to poll the Splunk REST API:

<div style="text-align: center;">

```mermaid
graph LR
    A["<div style='font-size: 16px;'>🔍 Splunk API</div><div style='font-size: 14px;'>REST Endpoint</div>"] --> B["<div style='font-size: 16px;'>🛤️ Camel Route</div><div style='font-size: 14px;'>netty-http</div>"]
    B --> C["<div style='font-size: 16px;'>⚙️ 10x Pipeline</div><div style='font-size: 14px;'>Transform</div>"]
    C --> D["<div style='font-size: 16px;'>📈 TenXSummary</div><div style='font-size: 14px;'>Time-Series</div>"]

    classDef splunk fill:#9333ea88,stroke:#7c3aed,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef camel fill:#2563eb88,stroke:#1d4ed8,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef pipeline fill:#059669,stroke:#047857,color:#ffffff,stroke-width:2px,rx:8,ry:8
    classDef objects fill:#ea580c88,stroke:#c2410c,color:#ffffff,stroke-width:2px,rx:8,ry:8

    class A splunk
    class B camel
    class C pipeline
    class D objects
```

</div>

=== ":material-account-key-outline: Prerequisites"

    ??? tenx-user "Splunk User Permissions"

        The Splunk user account needs the following capabilities:

        - `search` - Execute searches
        - `rest_apps_management` - Access REST API
        - `list_inputs_edit` (optional) - For advanced input management

    ??? tenx-cloud "Network Requirements"

        - Outbound HTTPS access to the Splunk management port (default: 8089)
        - For Splunk Cloud, add the host's IP to the allow list

=== ":material-wrench-outline: Troubleshooting"

    ??? tenx-troubleshoot "SSL Certificate Errors"

        - **Error:** `PKIX path building failed` or `unable to find valid certification path`
        - **Fix:** import the Splunk CA certificate into the Java truststore. In a test environment, set `verifySSL: false`.

    ??? tenx-troubleshoot "Authentication Failures"

        - **Error:** `401 Unauthorized` or `Authentication failed`
        - **Fix:** check the user's capabilities, and test the credentials:

        ```bash
        curl -k -u username:password https://splunk-host:8089/services/server/info
        ```

    ??? tenx-troubleshoot "No Results Returned"

        - **Symptom:** the pipeline starts and processes no events.
        - **Fix:** run the search in Splunk over the same time range, and check `totalEventsLimit` and `enabled: true`.

    ??? tenx-troubleshoot "Connection Timeouts"

        - **Error:** `Connection timed out` or `Read timed out`
        - **Fix:** open port 8089 from this host, and raise `totalDuration` on a slow network.

    ??? tenx-troubleshoot "Rate Limiting"

        - **Error:** `429 Too Many Requests`
        - **Fix:** raise the polling interval with `queryInterval: $=parseDuration("10s")`.

=== ":material-shield-lock-outline: Security"

    ??? tenx-auth "Credential Management"

        Never hardcode credentials in configuration files:

        ```yaml
        # Good - uses environment variables
        username: $=TenXEnv.get("SPLUNK_USERNAME")
        password: $=TenXEnv.get("SPLUNK_PASSWORD")

        # Bad - hardcoded credentials
        username: admin
        password: secret123
        ```

    ??? tenx-keyfiles "SSL/TLS"

        - Always use `protocol: https` (default)
        - Only disable `verifySSL` in development environments
        - For production with custom CAs, import certificates to Java truststore

    ??? tenx-config "Network Security"

        - Use VPN or private networking when possible
        - Restrict Splunk API access to known IP ranges
        - Consider using Splunk tokens instead of username/password where supported

