# DNSControl

DNSControl manages public Cloudflare records and separate internal views on
Technitium and UniFi. The NAS receives Technitium's zones through catalog
replication; UniFi provides an independent copy during NAS or Kubernetes outages.

Edit [settings.json](settings.json) for desired records. Both providers use the
same explicit gateway names in the `jetersen.dev` zone and infrastructure entries
in their declared zones. Add gateway hostnames to `gatewayNames` alongside their
routes. DNSControl does not discover routes or wait for them
to become ready. Never add wildcards beneath a DHCP search suffix.
CI checks committed route hostnames against the explicit DNS names when Kubernetes
manifests change, including hostnames declared in Helm values.

Kubernetes apps use `*.jetersen.dev`; `lan.jetersen.dev` is reserved for
infrastructure names. Jellyfin's IoT endpoint uses a dedicated IPv4 address.

Validate both address families for explicit IPv4-only names. Keep dedicated
endpoints IPv4-only in both views.

## Validation

Run from the repository root with the Go version pinned in [compat/go.mod](compat/go.mod):

```sh
bash infrastructure/dns/install.sh /tmp/dnscontrol-tools
/tmp/dnscontrol-tools/dnscontrol check --config infrastructure/dns/dnsconfig.js
```

The configuration uses ES5 syntax for DNSControl's embedded Otto runtime.
The compatibility build treats private record type 65281 as opaque data to avoid
a collision between Technitium forwarders and AdGuard records. Preserve
forwarders and validate both internal zones when changing this build.
`install.sh` reuses the runner's bundled binary when its fingerprint matches.
Go ignores `replace` directives in dependency modules, so
[sync-compat-deps.py](sync-compat-deps.py) keeps [compat/go.mod](compat/go.mod)
aligned with DNSControl's `replace` directives and `codeberg.org/miekg/dns`
version during upgrades.

## Deployment

Set the repository variable `DNSCONTROL_ENABLED=true` and configure these secrets:

- `DNSCONTROL_CF_API_TOKEN`
- `DNSCONTROL_UNIFI_API_KEY`
- `DNSCONTROL_TECHNITIUM_TSIG_SECRET`

Reserve a stable address for Rocket and allow its observed source address in
both Technitium zones' transfer and update ACLs. Preserve TSIG restrictions.
Run a manual preview after address changes. Select the Kubernetes runner for
fallback if its source network remains authorized. Keep TLS verification enabled and
configure Technitium's AXFR and update keys. One job
validates the configuration, then reconciles all three providers in a single
DNSControl invocation. Only the reconciliation step receives provider credentials.

Changes on `main` run `push`, which prints and applies corrections. Manual dispatch
runs `preview` unless `apply=true`; there is no scheduled reconciliation. Pull
requests only run local validation. Runs are serialized. Provider initialization
must succeed before DNSControl can reconcile the views.

Keep LAN wildcard domains out of runner DNS search suffixes. Some resolvers
retry through search domains after an absolute AAAA query returns no data, even
when the A query succeeds.

`NO_PURGE` preserves records managed elsewhere, including ACME and DNSSEC records.
It also retains removed declarations: deleting an entry does not delete its DNS
record. Review explicit deletions with retention rules for externally managed
records. Technitium forwarders, replication ACLs, and TSIG keys remain server-managed.
