#!/usr/bin/env bash
# Runs the API on Kubernetes (AKS), connected to the same managed Postgres as Container Apps.
# Prereqs: deploy-azure.sh (or Terraform) already ran, az + kubectl installed, az login done.
# Usage:
#   export DOCKERHUB_USER=<you> PG_ADMIN_PASSWORD='<same password>' SUFFIX=<same suffix>
#   ./scripts/deploy-aks.sh
set -euo pipefail

: "${DOCKERHUB_USER:?}" "${PG_ADMIN_PASSWORD:?}" "${SUFFIX:?}"
IMAGE_TAG="${IMAGE_TAG:-1.0}"
RG="rg-notes-${SUFFIX}"
AKS="aks-notes-${SUFFIX}"
PG_HOST="pg-notes-${SUFFIX}.postgres.database.azure.com"
STORAGE="stnotes${SUFFIX}"
IMAGE="docker.io/${DOCKERHUB_USER}/notes-api:${IMAGE_TAG}"

echo "== AKS cluster (skipped if Terraform already created it)"
if ! az aks show -g "$RG" -n "$AKS" -o none 2>/dev/null; then
  az provider register --namespace Microsoft.ContainerService --wait
  az aks create -g "$RG" -n "$AKS" --node-count 1 --node-vm-size Standard_B2s \
    --tier free --generate-ssh-keys -o none
fi
az aks get-credentials -g "$RG" -n "$AKS" --overwrite-existing

echo "== namespace, secret and config"
kubectl apply -f k8s/namespace.yaml
# The password is URL-encoded so special characters don't break the connection string.
PG_PASS_ENC="$(node -e 'console.log(encodeURIComponent(process.argv[1]))' "$PG_ADMIN_PASSWORD")"
kubectl -n notes create secret generic notes-db \
  --from-literal=DB_URL="postgres://notesadmin:${PG_PASS_ENC}@${PG_HOST}:5432/notes" \
  --dry-run=client -o yaml | kubectl apply -f -
WEB_URL="$(az storage account show -g "$RG" -n "$STORAGE" --query primaryEndpoints.web -o tsv)"
kubectl -n notes create configmap notes-config \
  --from-literal=CORS_ORIGIN="${WEB_URL%/}" --from-literal=APP_VERSION="$IMAGE_TAG" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "== API deployment, service, autoscaler"
sed "s|IMAGE_PLACEHOLDER|${IMAGE}|" k8s/deployment.yaml | kubectl apply -f -
kubectl apply -f k8s/service.yaml -f k8s/hpa.yaml
kubectl -n notes rollout status deployment/notes-api --timeout=180s

echo "== waiting for the public IP"
for _ in $(seq 1 60); do
  IP="$(kubectl -n notes get svc notes-api -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
  [ -n "$IP" ] && break
  sleep 5
done

cat <<OUT

DONE
  API on AKS: http://${IP}/api/message   (notes: http://${IP}/api/notes)
  Pods:       kubectl -n notes get pods
  Delete only the cluster:  az aks delete -g ${RG} -n ${AKS} --yes --no-wait
OUT
