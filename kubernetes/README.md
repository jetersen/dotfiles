# Kubernetes

Bootstrap the `homelab` Kubernetes context with Cilium CNI, Flux Operator, and Flux Instance:

```bash
fish kubernetes/cluster/bootstrap.fish
```

Bootstrap installs Gateway API and Envoy Gateway CRDs before Cilium. See
[Talos setup](talos/README.md) for networking and access requirements.

The [Flux instance](cluster/flux-instance/app/helmrelease.yaml) uses the same
source during bootstrap and reconciliation. The `homelab` OCIRepository pulls
`oci://forgejo.jetersen.dev/jetersen/iac/flux:main` and syncs `kubernetes/flux`.
[Secrets](flux/secrets/cluster-secrets.yaml) sync independently.

See the [networking overview](../NETWORKING.md) for network boundaries, DNS,
remote access, and discovery constraints.
