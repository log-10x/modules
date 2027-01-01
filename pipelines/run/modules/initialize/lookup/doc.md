---
icon: material/table-eye
---

Adds fields to events from CSV [lookup](https://doc.log10x.com/api/js/#TenXLookup) files.

Example: map [HTTP status codes](https://github.com/Mr-Pi/httpStatusCodes/blob/master/priv/http-status-codes-1.csv?plain=1) to readable messages.

Lookup files [reload](https://doc.log10x.com/run/reload/) when they change. Deliver them from [GitHub](https://doc.log10x.com/config/github/), or from a ConfigMap with the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/). The macro reads `*.csv` and `*.json`; name TSV files in its keys.
