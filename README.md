# Notes app: 3 services in the cloud

| Service | Tech | Where it runs |
|---|---|---|
| Frontend | React (Vite), my own "Sticky" notes board (written for this assignment) | Azure Blob Storage static website |
| API | Node.js 22 + Express (non-Go), in a container | Azure Container Apps (image on Docker Hub), and also on **AKS** (Kubernetes) |
| Managed resource | PostgreSQL 16 | Azure Database for PostgreSQL Flexible Server |

The browser calls the API; the API reads and writes notes in Postgres.

| Endpoint | What it does |
|---|---|
| `GET /api/message` | greeting + running version (commit SHA when deployed by CI) |
| `GET /api/notes` | list notes `{id, text, created_at}` |
| `POST /api/notes` | add a note `{text}` (1-500 chars) |
| `PATCH /api/notes/:id` | edit a note's text |
| `DELETE /api/notes/:id` | delete a note |
| `/livez`, `/readyz` | health probes (used by Container Apps and Kubernetes) |

Frontend features: add / edit in place (✎ or double-click) / delete / pin notes, dark & light theme,
loading, empty and error states, footer with API status and version. The API URL is read at runtime
from `config.js`, so the same build works locally and in Azure.

## Repo layout
```
api/              Express API + Dockerfile
web/              React frontend + Dockerfile (nginx, for local runs)
compose.yaml      whole app locally
scripts/          deploy-azure.sh (az CLI), deploy-aks.sh (API on Kubernetes)
infra/terraform/  the same Azure resources as code (extra)
k8s/              Kubernetes manifests for the API (extra)
.github/workflows CI/CD pipeline (extra)
```

## Good practices applied
- **Config in environment variables:** `PORT`, `APP_MESSAGE`, `APP_VERSION`, `CORS_ORIGIN`, `DB_URL`, `DB_SSL`. Nothing hard-coded.
- **No secrets in code:** the DB password is passed at runtime (`.env`/shell locally, Container Apps *secret* in the cloud, Kubernetes *Secret* on AKS, `TF_VAR_` env var for Terraform). `.env*`, `*.tfvars` and `*.tfstate` are git-ignored.
- **Reasonable images:** multi-stage builds, `node:22-alpine`, dev dependencies left out, non-root user (`USER node`), dependency layer before code layer (cache), pinned tags (no `latest`).
- **Stateless API:** all state is in Postgres; logs are JSON on stdout; graceful shutdown on SIGTERM; `/livez` and `/readyz` probes.

## Run locally
```bash
docker compose up --build   # web http://localhost:3000, API http://localhost:8081/api/message
docker compose down         # notes kept in the dbdata volume
docker compose down -v      # notes deleted
```

## Deploy to Azure (az CLI)
```bash
docker login
docker build --platform linux/amd64 -t <you>/notes-api:1.0 ./api
docker push <you>/notes-api:1.0

az login
export DOCKERHUB_USER=<you> PG_ADMIN_PASSWORD='<strong password>' SUFFIX=<short unique lowercase, e.g. dar42>
export LOCATION=spaincentral      # change if a policy error says the region is not allowed
./scripts/deploy-azure.sh
```
The script prints the API URL and the frontend URL. Delete everything afterwards:
`az group delete -n rg-notes-<SUFFIX> --yes --no-wait`.

## Extra 1: Terraform (infrastructure as code)
`infra/terraform/` declares the same resources: resource group, Postgres Flexible Server + `notes`
database + "allow Azure services" firewall rule, storage account with static website, Log Analytics +
Container Apps environment + the API Container App (DB URL stored as a secret), and optionally AKS.
Use it **instead of** `deploy-azure.sh` (not both on the same suffix).

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars        # fill suffix, dockerhub_user (git-ignored)
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
export TF_VAR_pg_admin_password='<strong password>'
terraform init
terraform plan
terraform apply                                       # add -var create_aks=true for the AKS cluster
terraform output                                      # api_url, web_url, storage_account ...
```
Then upload the frontend (Terraform creates the storage, the files are a build artifact):
```bash
npm --prefix web ci && npm --prefix web run build
echo "window.APP_CONFIG = { apiUrl: \"$(terraform -chdir=infra/terraform output -raw api_url)\" };" > web/dist/config.js
az storage blob upload-batch --account-name $(terraform -chdir=infra/terraform output -raw storage_account) \
  -s web/dist -d '$web' --overwrite
```
Delete: `terraform destroy`.

## Extra 2: API on Kubernetes (AKS)
`k8s/` has a Deployment (2 replicas, rolling update with zero downtime, readiness/liveness probes,
CPU/memory limits, non-root, read-only filesystem), a LoadBalancer Service (public IP, port 80) and a
HorizontalPodAutoscaler (2-5 pods on CPU). It uses the **same image** and the **same managed Postgres**.

```bash
# after deploy-azure.sh (or Terraform), same env vars as above
./scripts/deploy-aks.sh      # creates the AKS cluster if missing, secret, config, deploys, prints the IP
kubectl -n notes get pods,svc,hpa
curl http://<IP>/api/notes   # same notes as the frontend shows -> same database
```
The DB password goes into a Kubernetes Secret created by the script, never into the YAML files.
The frontend keeps using the Container Apps URL (HTTPS); the AKS service is plain HTTP on a public IP,
and an HTTPS page can't call an HTTP API (mixed content), so the AKS API is shown directly in the browser/curl.
Delete only the cluster: `az aks delete -g rg-notes-<SUFFIX> -n aks-notes-<SUFFIX> --yes --no-wait`.

## Extra 3: CI/CD pipeline
`.github/workflows/ci.yml`, on every push and pull request:
1. **checks**: API syntax check, frontend build, `terraform fmt` + `validate`, Kubernetes manifests validated with kubeconform.
2. **build**: builds the web image and the API image (tagged with the commit SHA); on `main` pushes the API image to Docker Hub.
3. **deploy** (main only): `az containerapp update` with the new image -> new revision; `/api/message` shows the commit.
4. **deploy-aks** (main only, if `AKS_CLUSTER_NAME` is set): `kubectl set image` -> rolling update on Kubernetes.

Setup: repo → Settings → Secrets and variables → Actions:
- Secret `DOCKERHUB_TOKEN`; variables `DOCKERHUB_USERNAME`, `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `AZURE_RESOURCE_GROUP`, `CONTAINER_APP_NAME` (`notes-api`), optional `AKS_CLUSTER_NAME` (`aks-notes-<SUFFIX>`).
- Azure identity with OIDC (no password): create a managed identity, add a federated credential for this repo's `main` branch, and give it *Contributor* on the resource group (same commands as the seminar README, section 8). Contributor is also enough to get the AKS credentials.
