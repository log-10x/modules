---
icon: material/play-circle-outline
---

Run the Retriever on your own machine: upload a log line, query it, and read the match.

The steps use [minikube](https://minikube.sigs.k8s.io/) with [LocalStack](https://localstack.cloud/), which needs no AWS account, or with your own AWS account. For production, see the [deployment guide](https://doc.log10x.com/apps/retriever/deploy/).

## :material-clipboard-play-outline: Setup

???+ tenx-bootstrap "Step 1: Prerequisites"

    | Requirement | Description |
    |-------------|-------------|
    | Log10x License | Optional: [MCP sign-in](https://doc.log10x.com/apps/mcp/) mints an API key for full functionality. |
    | minikube | Local Kubernetes cluster ([install guide](https://minikube.sigs.k8s.io/docs/start/)) |
    | kubectl | Kubernetes CLI ([install guide](https://kubernetes.io/docs/tasks/tools/)) |
    | Helm | Kubernetes package manager ([install guide](https://helm.sh/docs/intro/install/)) |
    | Terraform | Infrastructure as code tool ([install guide](https://developer.hashicorp.com/terraform/install)) |
    | AWS CLI | For testing S3/SQS operations ([install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)) |
    | AWS Account | **Required only for the AWS backend tab.** An AWS account with permissions to create S3 buckets, SQS queues, and S3 event notifications. Not needed when using LocalStack. |

??? tenx-minikube "Step 2: Start minikube"

    Start your local Kubernetes cluster:

    ```bash
    minikube start --cpus=4 --memory=8192
    ```

    Verify the cluster is running:

    ```bash
    kubectl cluster-info
    ```

??? tenx-cloud "Step 3: Configure Storage Backend"

    === ":material-server: LocalStack"

        [LocalStack](https://localstack.cloud/) emulates S3 and SQS inside your cluster, so no AWS account is needed.

        **Add the LocalStack Helm repository:**

        ```bash
        helm repo add localstack https://localstack.github.io/helm-charts
        helm repo update
        ```

        **Create namespace and install LocalStack:**

        ```bash
        kubectl create namespace localstack

        helm upgrade --install localstack localstack/localstack \
          --namespace localstack \
          --set service.type=ClusterIP \
          --set "extraEnvVars[0].name=SERVICES" \
          --set "extraEnvVars[0].value=s3\,sqs" \
          --wait --timeout 180s
        ```

        **Start port-forward to LocalStack** (keep this running in a separate terminal):

        ```bash
        kubectl port-forward -n localstack svc/localstack 4566:4566
        ```

        **Verify LocalStack is running:**

        ```bash
        curl http://localhost:4566/_localstack/health
        ```

    === ":fontawesome-brands-aws: AWS"

        Terraform creates the S3 buckets and SQS queues in your AWS account. This tab also shows query progress through CloudWatch Logs.

        **Export your AWS credentials as environment variables.** Terraform passes them to the retriever pods in minikube, so they can reach S3 and SQS. For production, use [IAM Roles for Service Accounts](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html).

        If you already have credentials configured via `aws configure` (stored in `~/.aws/credentials`), export them:

        ```bash
        export AWS_ACCESS_KEY_ID=$(aws configure get aws_access_key_id)
        export AWS_SECRET_ACCESS_KEY=$(aws configure get aws_secret_access_key)
        export AWS_DEFAULT_REGION=$(aws configure get region || echo "us-east-1")
        ```

        Otherwise, set them directly:

        ```bash
        export AWS_ACCESS_KEY_ID=YOUR_ACCESS_KEY
        export AWS_SECRET_ACCESS_KEY=YOUR_SECRET_KEY
        export AWS_DEFAULT_REGION=us-east-1
        ```

        Verify the environment variables are set and valid:

        ```bash
        echo "AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID"
        aws sts get-caller-identity
        ```

??? tenx-terraform "Step 4: Deploy with Terraform"

    === ":material-server: LocalStack"

        Download the [Terraform configuration](https://github.com/log-10x/terraform-aws-tenx-retriever/blob/main/examples/local-localstack/main.tf) and deploy:

        ```bash
        mkdir -p retriever-local && cd retriever-local
        curl -sLO https://raw.githubusercontent.com/log-10x/terraform-aws-tenx-retriever/main/examples/local-localstack/main.tf
        terraform init
        terraform apply \
          -var="tenx_api_key=YOUR_API_KEY"
        ```

        This uses the built-in configuration. To use your own, [mount a configuration folder](#mount-a-configuration-folder).

        Ensure LocalStack port-forward is running before applying (`kubectl port-forward -n localstack svc/localstack 4566:4566`).

    === ":fontawesome-brands-aws: AWS"

        Download the [Terraform configuration](https://github.com/log-10x/terraform-aws-tenx-retriever/blob/main/examples/local-aws/main.tf) and deploy:

        ```bash
        mkdir -p retriever-local && cd retriever-local
        curl -sLO https://raw.githubusercontent.com/log-10x/terraform-aws-tenx-retriever/main/examples/local-aws/main.tf
        terraform init
        terraform apply \
          -var="tenx_api_key=YOUR_API_KEY" \
          -var="aws_access_key_id=$AWS_ACCESS_KEY_ID" \
          -var="aws_secret_access_key=$AWS_SECRET_ACCESS_KEY"
        ```

        This uses the built-in configuration. To use your own, [mount a configuration folder](#mount-a-configuration-folder).

        The AWS example includes a CloudWatch Logs log group (`/tenx/{resource_prefix}/query`) for real-time query progress tracking. See [Query](query.md) for how to follow query events.

    **Verify deployment:**

    ```bash
    # Check pods are running (should show 2/2 READY for Fluent Bit sidecar)
    kubectl get pods -n log10x-retriever

    # View retriever logs
    kubectl logs -n log10x-retriever -l app=retriever-10x -c retriever-10x-all-in-one --tail=50
    ```

    The log shows `Listening on: http://0.0.0.0:8080` when the Retriever is ready.

??? tenx-objectstorageindex "Step 5: Test Indexing"

    Upload a log file. Files that end in `.log` are indexed as they arrive.

    === ":material-server: LocalStack"

        ```bash
        # Configure AWS CLI for LocalStack
        export AWS_ACCESS_KEY_ID=test
        export AWS_SECRET_ACCESS_KEY=test
        export AWS_DEFAULT_REGION=us-east-1

        # Create test log file with current timestamp
        echo "{\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"level\":\"ERROR\",\"message\":\"Test error\"}" > test.log

        # Upload to S3 (triggers auto-indexing via S3 notification)
        aws --endpoint-url=http://localhost:4566 s3 cp test.log s3://retriever-logs/app/test.log

        # Check index was created (within 5-15 seconds)
        aws --endpoint-url=http://localhost:4566 s3 ls s3://retriever-index/indexed/ --recursive
        ```

    === ":fontawesome-brands-aws: AWS"

        ```bash
        # Create test log file with current timestamp
        echo "{\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"level\":\"ERROR\",\"message\":\"Test error\"}" > test.log

        # Upload to S3 (triggers auto-indexing via S3 notification)
        aws s3 cp test.log s3://retriever-logs/app/test.log

        # Check index was created (within 5-15 seconds)
        aws s3 ls s3://retriever-index/indexed/ --recursive
        ```

    Check the log for the indexed file:

    ```bash
    kubectl logs -n log10x-retriever -l app=retriever-10x -c retriever-10x-all-in-one --tail=50
    ```

    Look for `IndexFilterStats - index complete`.

??? tenx-objectstoragequery "Step 6: Test Querying"

    **Start port-forward to retriever service** (in a separate terminal):

    ```bash
    kubectl port-forward -n log10x-retriever svc/retriever-retriever-10x-all-in-one 8080:80
    ```

    === ":material-server: LocalStack"

        Quick test via curl:

        ```bash
        curl -X POST http://localhost:8080/streamer/query \
          -H "Content-Type: application/json" \
          -d '{
            "from": "now(\"-5m\")",
            "to": "now()",
            "search": "severity_level == \"ERROR\""
          }'
        ```

        The endpoint returns HTTP 200 when it accepts the query. Events reach Fluent Bit within about a minute.

        Check the Fluent Bit container logs for streamed events:

        ```bash
        kubectl logs -n log10x-retriever -l app=retriever-10x -c fluent-bit --tail=50
        ```

        Expected output:

        ```
        [0] tenx-cloud-retriever: [[<epoch>, {}], {"stream"=>"stderr", "log"=>"<your matched log entry>", ...}]
        ```

        Matched events carry the tag `tenx-cloud-retriever`.

    === ":fontawesome-brands-aws: AWS"

        **Send a query** using the [Query Console](https://doc.log10x.com/apps/retriever/query/) web GUI or CLI. It shows query progress through CloudWatch Logs.

        Monitor streamed events via Fluent Bit:

        ```bash
        kubectl logs -n log10x-retriever -l app=retriever-10x -c fluent-bit --tail=50
        ```

        Expected output:

        ```
        [0] tenx-cloud-retriever: [[<epoch>, {}], {"stream"=>"stderr", "log"=>"<your matched log entry>", ...}]
        ```

        Matched events carry the tag `tenx-cloud-retriever`.

??? tenx-delete "Step 7: Teardown"

    Remove all local testing resources when done.

    === ":material-server: LocalStack"

        ```bash
        # Destroy Terraform resources (S3, SQS, Helm release)
        cd retriever-local
        terraform destroy -var="tenx_api_key=YOUR_API_KEY"

        # Remove LocalStack
        helm uninstall localstack -n localstack
        kubectl delete namespace localstack

        # Optional: Delete minikube cluster entirely
        minikube delete
        ```

    === ":fontawesome-brands-aws: AWS"

        ```bash
        # Empty S3 buckets first (required before destroy)
        aws s3 rm s3://retriever-logs/ --recursive
        aws s3 rm s3://retriever-index/ --recursive

        # Destroy Terraform resources
        cd retriever-local
        terraform destroy \
          -var="tenx_api_key=YOUR_API_KEY" \
          -var="aws_access_key_id=$AWS_ACCESS_KEY_ID" \
          -var="aws_secret_access_key=$AWS_SECRET_ACCESS_KEY"

        # Optional: Delete minikube cluster
        minikube delete
        ```

## :material-tune: Optional configuration

??? tenx-config "Mount a configuration folder"

    Clone and mount [github.com/log-10x/config](https://github.com/log-10x/config) to change metric outputs, symbol files and engine settings.

    ```bash
    cd ~
    git clone https://github.com/log-10x/config.git my-tenx-config
    ```

    Start the mount and let it run persistently in the background:

    === ":fontawesome-brands-linux: Linux / macOS"

        ```bash
        nohup minikube mount ~/my-tenx-config:/mnt/tenx-config > /tmp/minikube-mount.log 2>&1 &
        ```

    === ":fontawesome-brands-windows: Windows"

        ```bash
        minikube mount "C:/path/to/my-tenx-config":/mnt/tenx-config
        ```
        (Windows users: run this in a dedicated command prompt that you keep open)

    The mount process will continue running even if your terminal closes. To verify it's running:

    ```bash
    ps aux | grep "minikube mount" | grep -v grep
    ```

    Add `-var="local_config_path=/mnt/tenx-config"` to the `terraform apply` command. After a later change to the folder, restart the pods:

    ```bash
    kubectl rollout restart deployment -n log10x-retriever -l app=retriever-10x
    ```

??? tenx-eventoutputs "Send events to an analyzer"

    A [Fluent Bit](https://doc.log10x.com/run/output/event/fluentbit/) sidecar in each retriever pod writes matched events to `stdout` by default. To send them to an analyzer, change the `fluentBit.output` section in your Terraform `main.tf`:

    === ":material-console: stdout"

        Default for local testing. Events print to container logs.

        ```hcl
        fluentBit = {
          output = { type = "stdout" }
        }
        ```

        View output: `kubectl logs -n log10x-retriever -l app=retriever-10x -c fluent-bit`

    === ":simple-elasticsearch: Elasticsearch"

        ```hcl
        fluentBit = {
          output = {
            type = "elasticsearch"
            config = {
              elasticsearch = {
                host  = "elasticsearch.example.com"
                port  = 9200
                index = "logs"
                # httpUser = "elastic"        # Optional auth
                # httpPassword = "changeme"   # Use extraEnv with secretKeyRef instead
              }
            }
          }
        }
        ```

    === ":simple-splunk: Splunk"

        ```hcl
        fluentBit = {
          output = {
            type = "splunk"
            config = {
              splunk = {
                host  = "splunk-hec.example.com"
                port  = 8088
                token = "YOUR-HEC-TOKEN"  # Use extraEnv with secretKeyRef instead
                # index = "main"          # Optional index override
              }
            }
          }
        }
        ```

    === ":simple-datadog: Datadog"

        ```hcl
        fluentBit = {
          output = {
            type = "datadog"
            config = {
              datadog = {
                apiKey = "YOUR-DD-API-KEY"  # Use extraEnv with secretKeyRef instead
                # host = "http-intake.logs.datadoghq.com"  # Default US
                # host = "http-intake.logs.datadoghq.eu"   # EU region
              }
            }
          }
        }
        ```

    === ":material-aws: CloudWatch"

        ```hcl
        fluentBit = {
          output = {
            type = "cloudwatch"
            config = {
              cloudwatch = {
                region        = "us-east-1"
                logGroupName  = "/aws/retriever/events"
                logStreamPrefix = "stream-"
                # autoCreateGroup = true  # Create log group if missing
              }
            }
          }
        }
        ```

        Pods need AWS credentials to write to CloudWatch. For local testing, add `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` to `extraEnv`. For production EKS, use [IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html) instead.

    === ":material-aws: S3"

        ```hcl
        fluentBit = {
          output = {
            type = "s3"
            config = {
              s3 = {
                bucket = "my-streamed-events"
                region = "us-east-1"
                # totalFileSize = "100M"     # Rotate after 100MB
                # uploadTimeout = "1m"       # Flush interval
              }
            }
          }
        }
        ```

        Pods need AWS credentials to write to S3. For local testing, add `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` to `extraEnv`. For production EKS, use [IRSA](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html) instead.

    Run `terraform apply` again to apply the change.

??? tenx-metricoutputs "Publish metrics"

    To publish metrics, enable an [output](https://doc.log10x.com/run/output/metric/) in the pipeline config.

    **Supported metric outputs:**

    | Output | Config Reference |
    |--------|------------------|
    | Prometheus Remote Write | [remote-write](#remote-write) |
    | Prometheus Push Gateway | [push-gateway](#push-gateway) |
    | Datadog | [datadog](#datadog) |
    | CloudWatch | [cloudwatch](#cloudwatch) |
    | Elastic | [elastic](#elastic) |

    [Mount a configuration folder](#mount-a-configuration-folder), then edit the files below.

    **Example: Enable Prometheus Remote Write** in your local pipeline config:

    ```yaml title="apps/retriever/stream/config.yaml"
    # Comment in the line enabling a custom remote write
    - run/output/metric/prometheus/remote-write  # https://doc.log10x.com/run/output/metric/prometheus/remote-write
    ```

    ```yaml title="pipelines/run/output/metric/prometheus/remote-write/config.yaml"
    # Fill the endpoint host and credentials
    - host: http://localhost:9090/api/v1/write # (REQUIRED)

      # 'user' for authentication
      user: my-username # (REQUIRED)

      # 'password' for authentication
      password: my-password # (REQUIRED)
    ```

    See the [Retriever run guide](https://doc.log10x.com/apps/retriever/run/#config-files) for the full list of configurable modules.

??? tenx-logfilters "Choose which files are indexed"

    By default, files that end in `.log` are indexed. To change this, set the Terraform variables in your `main.tf`:

    ```hcl
    # In the retriever_infra module block
    tenx_retriever_index_trigger_prefix = "app/"    # Only index files under the app/ prefix
    tenx_retriever_index_trigger_suffix = ".json"   # Only index .json files
    ```

    Leave `prefix` empty (`""`) to match all paths. The suffix is required. S3 event notifications need at least one filter criterion.

## :material-help-circle-outline: Troubleshooting

??? tenx-faq "No events appearing in Fluent Bit logs after query"

    1. **Wait 30-60 seconds**: on one node, the index, query and stream roles share resources.
    2. **Check the time range**: the query's `from`/`to` range must cover the timestamp in your log file. `now("-5m")` covers the last 5 minutes.
    3. **Verify query was accepted**: check retriever logs for `QueryWorker` entries:
       ```bash
       kubectl logs -n log10x-retriever -l app=retriever-10x -c retriever-10x-all-in-one --tail=100 | grep -i query
       ```
    4. **Extend processing timeout** by adding `"processingTimeMs": 300000` to your query request body. See [query API reference](https://doc.log10x.com/api/launch/#quarkus) for details.

??? tenx-faq "Query returns no results due to incorrect epoch timestamps or clock skew"

    **Use the [`now()` function](https://doc.log10x.com/api/js/#TenXDate.now) for relative time ranges**: it returns epoch milliseconds and accepts an offset string:

    - `now()`: current time
    - `now("-5m")`: 5 minutes ago
    - `now("-1h")`: 1 hour ago

    If you must use literal epochs, ensure they're in **milliseconds** (not seconds). A common mistake is passing epoch seconds (e.g., `1769076000`) instead of milliseconds (`1769076000000`). Multiply seconds by 1000.

    Additionally, minikube's clock can drift from the host machine after sleep/hibernate. If the retriever's log timestamps don't match your wall clock, resync minikube's clock:

    ```bash
    minikube ssh -- sudo chronyc makestep
    ```

    If `chronyc` is not available, restart minikube instead: `minikube stop && minikube start`.

??? tenx-faq "LocalStack connectivity issues (LocalStack only)"

    If AWS CLI commands fail, re-export the LocalStack environment variables:

    ```bash
    export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION=us-east-1
    ```

    Verify LocalStack health and resources:

    ```bash
    # Verify LocalStack is healthy
    curl http://localhost:4566/_localstack/health

    # Check S3 buckets exist
    aws --endpoint-url=http://localhost:4566 s3 ls

    # Check SQS queues exist
    aws --endpoint-url=http://localhost:4566 sqs list-queues
    ```

??? tenx-faq "Terraform errors (AWS only)"

    **S3 bucket name conflict:**

    ```
    Error: creating Amazon S3 Bucket: BucketAlreadyExists
    ```

    S3 bucket names are globally unique across all AWS accounts. Change the `resource_prefix` variable in your `main.tf` to use a unique name:

    ```hcl
    variable "resource_prefix" {
      default = "retriever-myname-12345"  # Add your name/ID to ensure uniqueness
    }
    ```

    **Insufficient permissions:**

    ```
    Error: creating SQS Queue: AccessDenied
    ```

    Your AWS credentials need permissions for S3, SQS, and S3 event notifications. Verify your IAM user/role has the required policies:

    - `s3:CreateBucket`, `s3:PutBucketNotification`, `s3:PutObject`, `s3:GetObject`, `s3:DeleteObject`, `s3:DeleteBucket`
    - `sqs:CreateQueue`, `sqs:GetQueueAttributes`, `sqs:SetQueueAttributes`, `sqs:DeleteQueue`, `sqs:SendMessage`, `sqs:ReceiveMessage`

    **State lock error:**

    ```
    Error: Error acquiring the state lock
    ```

    A previous Terraform run was interrupted. Remove the lock:

    ```bash
    terraform force-unlock LOCK_ID
    ```

    Or if using local state, delete `.terraform.lock.hcl` and retry.
