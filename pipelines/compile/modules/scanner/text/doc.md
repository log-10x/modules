---
icon: material/code-json
---

Extracts [symbol](https://doc.log10x.com/run/transform/structure/#symbols) values from text/binary files using plain text tokenization or [Jackson](https://github.com/FasterXML/jackson) parsers.

Parses input by splitting lines with delimiters or using a [JsonFactory](https://fasterxml.github.io/jackson-core/javadoc/2.8/com/fasterxml/jackson/core/JsonFactory.html) for structured token reading.

For a service without source code, scan a sample log at compile time.

!!! note "Size limit"

    Files over 50KB are skipped to avoid slow parsing of machine-generated content.
