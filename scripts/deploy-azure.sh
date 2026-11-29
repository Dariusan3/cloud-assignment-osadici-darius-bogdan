#!/usr/bin/env bash
# Deploys the 3 services to Azure: Postgres (managed) + API (Container Apps) + web (Blob static website).
# Prereqs: az CLI logged in (az login), image already pushed to Docker Hub.
# Usage:
#   export DOCKERHUB_USER=<you> PG_ADMIN_PASSWORD='<strong password>' SUFFIX=<short unique, lowercase>
#   export LOCATION=spaincentral   # student subscriptions allow only some regions: change if you get a policy error
#   ./scripts/deploy-azure.sh
set -euo pipefail

: "${DOCKERHUB_USER:?}" "${PG_ADMIN_PASSWORD:?}" "${SUFFIX:?}"
LOCATION="${LOCATION:-spaincentral}"
IMAGE_TAG="${IMAGE_TAG:-1.0}"
RG="rg-notes-${SUFFIX}"
PG_NAME="pg-notes-${SUFFIX}"
STORAGE="stnotes${SUFFIX}"          # 3-24 chars, lowercase letters + digits
ENV_NAME="cae-notes-${SUFFIX}"
APP_NAME="notes-api"

az extension add --name containerapp --upgrade --only-show-errors
az provider register --namespace Microsoft.App --wait
az provider register --namespace Microsoft.OperationalInsights --wait

echo "== resource group"
az group create -n "$RG" -l "$LOCATION" -o none

echo "== managed Postgres (flexible server, burstable = cheapest)"
az postgres flexible-server create -g "$RG" -n "$PG_NAME" -l "$LOCATION" \
  --admin-user notesadmin --admin-password "$PG_ADMIN_PASSWORD" \
  --tier Burstable --sku-name Standard_B1ms --storage-size 32 --version 16 \
  --public-access 0.0.0.0 --yes -o none     # 0.0.0.0 = allow Azure services only
az postgres flexible-server db create -g "$RG" -s "$PG_NAME" -d notes -o none
# URL-encode the password so characters like @ or # don't break the connection string.
PG_PASS_ENC="$(node -e 'console.log(encodeURIComponent(process.argv[1]))' "$PG_ADMIN_PASSWORD")"
DB_URL="postgres://notesadmin:${PG_PASS_ENC}@${PG_NAME}.postgres.database.azure.com:5432/notes"

echo "== static website storage (frontend)"
az storage account create -g "$RG" -n "$STORAGE" -l "$LOCATION" --sku Standard_LRS --kind StorageV2 -o none
az storage blob service-properties update --account-name "$STORAGE" --static-website \
  --index-document index.html --404-document index.html --auth-mode login -o none 2>/dev/null || \
az storage blob service-properties update --account-name "$STORAGE" --static-website \
  --index-document index.html --404-document index.html -o none
WEB_URL="$(az storage account show -g "$RG" -n "$STORAGE" --query primaryEndpoints.web -o tsv)"
WEB_ORIGIN="${WEB_URL%/}"

echo "== Container Apps environment + API"
az containerapp env create -g "$RG" -n "$ENV_NAME" -l "$LOCATION" -o none
az containerapp create -g "$RG" -n "$APP_NAME" --environment "$ENV_NAME" \
  --image "docker.io/${DOCKERHUB_USER}/notes-api:${IMAGE_TAG}" \
  --target-port 8080 --ingress external \
  --min-replicas 0 --max-replicas 3 \
  --secrets "db-url=${DB_URL}" \
  --env-vars "DB_URL=secretref:db-url" "DB_SSL=true" "CORS_ORIGIN=${WEB_ORIGIN}" \
             "APP_MESSAGE=Hello from Azure Container Apps" "APP_VERSION=${IMAGE_TAG}" -o none
API_FQDN="$(az containerapp show -g "$RG" -n "$APP_NAME" --query properties.configuration.ingress.fqdn -o tsv)"
API_URL="https://${API_FQDN}"

echo "== build + upload frontend"
npm --prefix web ci
npm --prefix web run build
cat > web/dist/config.js <<JS
window.APP_CONFIG = { apiUrl: "${API_URL}" };
JS
az storage blob upload-batch --account-name "$STORAGE" -s web/dist -d '$web' --overwrite -o none

cat <<OUT

DONE
  API:      ${API_URL}/api/message
  Frontend: ${WEB_URL}
  Delete everything when finished (saves credit):  az group delete -n ${RG} --yes --no-wait
OUT
