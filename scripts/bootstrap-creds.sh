#!/usr/bin/env bash
set -euo pipefail

NS="platform-core"
BAO_POD="${BAO_POD:-openbao-0}"
NEXUS_POD="${NEXUS_POD:-nexus-0}"

kubectl -n "$NS" wait --for=condition=Ready "pod/${BAO_POD}" "pod/${NEXUS_POD}" --timeout=300s

# 1. OpenBao init & unseal
STATUS_JSON=$(kubectl -n "$NS" exec "$BAO_POD" -- bao status -format=json || true)
INITIALIZED=$(printf '%s' "$STATUS_JSON" | jq -r '.initialized // false')

if [ "$INITIALIZED" != "true" ]; then
  INIT_JSON=$(kubectl -n "$NS" exec "$BAO_POD" -- bao operator init -key-shares=1 -key-threshold=1 -format=json)
  BAO_UNSEAL_KEY=$(printf '%s' "$INIT_JSON" | jq -r '.unseal_keys_b64[0]')
  BAO_ROOT_TOKEN=$(printf '%s' "$INIT_JSON" | jq -r '.root_token')
  kubectl -n "$NS" exec "$BAO_POD" -- bao operator unseal "$BAO_UNSEAL_KEY" >/dev/null
else
  BAO_UNSEAL_KEY=$(kubectl -n "$NS" get secret bootstrap-creds -o jsonpath='{.data.bao_unseal_key}' 2>/dev/null | base64 -d || echo "")
  BAO_ROOT_TOKEN=$(kubectl -n "$NS" get secret bootstrap-creds -o jsonpath='{.data.bao_root_token}' 2>/dev/null | base64 -d || echo "")
  SEALED=$(printf '%s' "$STATUS_JSON" | jq -r '.sealed // true')
  if [ "$SEALED" = "true" ] && [ -n "$BAO_UNSEAL_KEY" ]; then
    kubectl -n "$NS" exec "$BAO_POD" -- bao operator unseal "$BAO_UNSEAL_KEY" >/dev/null
  fi
fi

# 2. Nexus admin password (fresh install file)
NEXUS_ADMIN_PASSWORD=$(kubectl -n "$NS" exec "$NEXUS_POD" -- sh -c 'cat /nexus-data/admin.password 2>/dev/null || true')

# 3. Persist ephemeral bootstrap secret
kubectl -n "$NS" create secret generic bootstrap-creds \
  --from-literal=bao_unseal_key="$BAO_UNSEAL_KEY" \
  --from-literal=bao_root_token="$BAO_ROOT_TOKEN" \
  --from-literal=nexus_admin_password="$NEXUS_ADMIN_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -

cat <<EOF

=== Bootstrap Credentials (ephemeral lab) ===
OPENBAO_UNSEAL_KEY=${BAO_UNSEAL_KEY}
OPENBAO_ROOT_TOKEN=${BAO_ROOT_TOKEN}
NEXUS_ADMIN_PASSWORD=${NEXUS_ADMIN_PASSWORD}
EOF
