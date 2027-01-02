#!/usr/bin/env fish

set DIR (dirname (status --current-filename))
set HELMRELEASE $DIR/helmrelease.yaml
set SOURCE $DIR/source.yaml

# Extract version from OCIRepository
set VERSION (yq -e '.spec.ref.tag' $SOURCE)
or exit 1
set CHART (yq -e '.spec.url' $SOURCE)
or exit 1

# Wait for flux-operator to be ready
echo "Waiting for flux-operator to be ready..."
kubectl --context homelab wait --for=condition=ready pod -l app.kubernetes.io/name=flux-operator -n flux-system --timeout=300s
or exit 1

# Extract values from HelmRelease and install/upgrade
yq -e -o yaml '.spec.values' $HELMRELEASE | helm upgrade --kube-context homelab --install flux-instance $CHART \
    --namespace flux-system \
    --version $VERSION \
    -f -
for code in $pipestatus
    test "$code" -eq 0; or exit 1
end
