---
icon: material/stamper
---

Identify unix/alphanumeric timestamp structures within [TenXTemplates](https://doc.log10x.com/run/template/#structure).

This component enables [TenXObjects](https://doc.log10x.com/api/js/#TenXObject) to access embedded timestamp values at runtime as 64-bit epoch values. 

For example, for the following Spark log event:
```
15/09/01 18:14:50 INFO spark.SecurityManager: Changing view acls to: yarn,yxsu1
```

The first 17 characters represent a timestamp. Each instance of this TenXTemplate can access its
own timestamp value via the [timestamp](https://doc.log10x.com/api/js/#TenXObject+timestamp) array field, which returns  
64-bit Unix epoch value(s) (e.g., 1000577690).

The date/time format of any timestamps found (e.g., 'DD/MM/YY HH:MM:SS') 
is encoded into the object's TenXTemplate. Later events of that template reuse the format.

#### Times with no date

A time with no date takes the `yyyy-MM-dd` date written just before it on the line, as in FortiGate's `date=2026-11-13 time=01:59:25`. Up to 16 characters may separate them, with no digits and no word other than `time`.

With no date on the line, it takes the day the line is read, so the lines of an older file get that day.

#### Times with no year

A date with no year, such as `Nov 23 12:07:10`, takes the latest year that is at most two days ahead of the clock ([timestampYearlessMaxAhead](#timestampyearlessmaxahead)). For a line read from a file, the count starts at the year the file was last written in.

#### Timestamps in compact events

A compact event stores each timestamp as one epoch value, so its instant is always kept. Its text comes back as follows:

| Written with | Comes back |
|---|---|
| `Z`, `+0000` or no zone | exactly as written |
| another offset or zone name, such as `-0700`, `+05:30`, `PDT` or `GMT` | the same instant, possibly written in another zone |

Line endings come back as follows:

| In the source | Comes back |
|---|---|
| CR LF between events in a file | LF |
| CR LF or a lone CR inside a multi-line event | as read |
| CR that a forwarder sends inside a record | as read |
| A file with no final newline | with one |
