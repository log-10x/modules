---
icon: fontawesome/brands/aws
---

Pulls S3 objects to disk for the [scan](https://doc.log10x.com/compile/scan/). Objects can be archives, binaries or symbol files from earlier runs.

Archives are expanded by the [archive](https://doc.log10x.com/compile/scanner/archive/) scanner. Symbol files are linked into the library with [mergeExistingUnits](https://doc.log10x.com/compile/link/#mergeexistingunits).

Objects are listed and downloaded with the [AWS CLI](https://docs.aws.amazon.com/cli/) and its credentials. Set the program in [s3PullCommand](#s3pullcommand).
