---
icon: material/globe-model
---

Adds the location of an event's IP address as fields: continent, country, subdivision, city, postal code, latitude and longitude. The locations come from a [GeoIP database](https://doc.log10x.com/api/js/#TenXLookup.loadGeoIPDB).

Database files [reload](https://doc.log10x.com/run/reload/) when they change. Deliver them from [GitHub](https://doc.log10x.com/config/github/), or from a ConfigMap with the [`@kubernetes` macro](https://doc.log10x.com/config/k8s/).
