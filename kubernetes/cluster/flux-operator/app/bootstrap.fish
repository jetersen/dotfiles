#!/usr/bin/env fish

set DIR (dirname (status --current-filename))
set HELMRELEASE $DIR/helmrelease.yaml
set SOURCE $DIR/source.yaml

# Extract version from OCIRepository
set VERSION (yq -e '.spec.ref.tag' $SOURCE)
or exit 1
set CHART (yq -e '.spec.url' $SOURCE)
or exit 1

# The private bootstrap provisions both credentials in the selected cluster.
kubectl --context homelab -n flux-system get secret homelab-oci-auth sops-age -o name >/dev/null
or begin
    echo "Run the private homelab-secrets bootstrap before installing Flux." >&2
    exit 1
end

# Extract values from HelmRelease and install/upgrade
yq -e -o yaml '.spec.values' $HELMRELEASE | helm upgrade --kube-context homelab --install flux-operator $CHART \
    --namespace flux-system \
    --version $VERSION \
    -f -
for code in $pipestatus
    test "$code" -eq 0; or exit 1
end
