---
icon: material/origin
---

Gives every event a readable name, such as `Receive_ListRecommendations_for_product_ids`. Events from one log statement share it, unless a value is itself a known word. The [Reporter](https://doc.log10x.com/apps/reporter/) reports cost by this name, and the [Receiver](https://doc.log10x.com/apps/receiver/) sets budgets by it.

For example, this line:

```
2025-04-17 14:32:40,287 INFO [main] [recommendation_server.py:47] - Receive ListRecommendations for product ids:['L9ECAV7KIM', '0PUK6V6EV0']
```

gets the name `Receive_ListRecommendations_for_product_ids`, whatever the product ids are.

<a id="pattern-identity-pattern-vs-template"></a>

## :material-tag-outline: Fields

| Field | Example | Option |
|---|---|---|
| `message_pattern` | `Receive_ListRecommendations_for_product_ids` | [`symbolMessageField`](#symbolmessagefield), on in the shipped configuration |
| Pattern hash | An 11-character hash of the name, for joins and metric tags | [`symbolMessageHashField`](#symbolmessagehashfield), off by default; metrics carry it either way |
| Origin | `recommendation_server.py:ListRecommendations` | [`symbolOriginField`](#symboloriginfield), off by default |
| Skeleton | The message with `~` for each word of the name and `$` for each value | [`symbolSkeletonField`](#symbolskeletonfield), off by default |

One log statement can produce several [templates](https://doc.log10x.com/run/template/). They share one name, unless a value is itself a known word.

<a id="message-extraction"></a>

## :material-target: What goes into a name

- **In:** the words of the message that the [symbol library](https://doc.log10x.com/compile/link/#symbol-library) knows from source code, in order, and a logger name printed before it.
- **Out:** numbers, IDs, timestamps, repeated words, and prefixes such as request IDs, thread names and node names.
- **Length:** up to [`symbolMaxLen`](#symbolmaxlen) characters, 120 by default.
- **No known word:** the name is `template_` plus a hash of the line's shape.

The message is the field named by `inputField`, such as `log`. For a stack trace, it is the exception line.

:material-github: See the [JavaScript implementation](https://github.com/log-10x/modules/blob/main/pipelines/run/modules/initialize/message/message-template.js) of this module on GitHub.

<a id="when-names-change"></a>

## :material-swap-horizontal: Stable names

A name stays the same across IDs, timestamps, nodes, restarts and pod renames. It changes when:

- the log statement's text changes;
- the symbol library is recompiled and a word on the line becomes known or unknown;
- an engine upgrade changes the naming rules.

A release that changes the naming rules or the default symbol library says so in its release notes.

## :material-file-document-outline: More examples

=== ":simple-opentelemetry: OTel Demo"

    ```json
    {
      "stream": "stderr",
      "log": "2025-04-17 14:32:40,287 INFO [main] [recommendation_server.py:47] - Receive ListRecommendations for product ids:['L9ECAV7KIM', '0PUK6V6EV0']",
      "kubernetes": { "container_name": "recommendationservice", "namespace_name": "default" }
    }
    ```

    **Pattern:** `Receive_ListRecommendations_for_product_ids`

    **Origin:** `recommendation_server.py:ListRecommendations`

=== ":simple-dotnet: .NET"

    A header record from the .NET console logger, then the message:

    ```json
    { "stream": "stdout", "log": "info: cart.cartstore.ValkeyCartStore[0]", "kubernetes": { "container_name": "cart" } }
    { "stream": "stdout", "log": "      GetCartAsync called with userId=02fec73e-9f03-11f0-9b9e-a666c4b68b87", "kubernetes": { "container_name": "cart" } }
    ```

    **Pattern:** `GetCartAsync_called_with_userId`

    **Origin:** `ValkeyCartStore.cs:ValkeyCartStore`

=== ":fontawesome-brands-java: Java"

    ```json
    {
      "stream": "stdout",
      "log": "2025-10-01 20:12:37 - oteldemo.AdService - Targeted ad request received for [accessories] trace_id=262794c5d52cea66092b4d8de7d1c6ed span_id=11dc1636e05888c3 trace_flags=01 ",
      "kubernetes": { "container_name": "ad", "namespace_name": "default" }
    }
    ```

    **Pattern:** `oteldemo_AdService_Targeted_ad_request_received_for`

    **Origin:** `AdService.java:getAds`

=== ":material-web: Web"

    ```json
    {
      "stream": "stdout",
      "log": "192.168.43.96 - - [01/Aug/2025:22:21:50 +0000] \"GET /products/LensCleaningKit.jpg HTTP/1.1\" 200 101928 \"http://frontend-proxy:8080/\" \"Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) HeadlessChrome/133.0.0.0 Safari/537.36\"",
      "kubernetes": { "container_name": "image-provider", "namespace_name": "default" }
    }
    ```

    **Pattern:** `GET_HTTP_http_frontend_proxy_Mozilla_X_Linux_AppleWebKit_KHTML_like_Gecko_Safari`

    **Origin:** none
