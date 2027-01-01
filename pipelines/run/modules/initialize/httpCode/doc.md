---
icon: material/web
---

Adds the HTTP [status code](https://en.wikipedia.org/wiki/List_of_HTTP_status_codes) of a log line, such as `404`, as a field.

For example, this line gets the field `http_code` with the value `404`:

```
192.168.43.96 - - [01/Aug/2025:22:21:50 +0000] "GET /products/lens.jpg HTTP/1.1" 404 153
```

Use the [lookup initializer](https://doc.log10x.com/run/initialize/lookup/) to map codes to messages, such as `200` to `OK`.
