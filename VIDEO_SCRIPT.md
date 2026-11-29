# Video outline (explanation + reflection, ~6-7 min)

Graded 25%: explain what you built and why, and reflect. Speak it in your own words; show the real cloud while you talk.
Grading map: base 9/10 = app works (50%) + good practices (25%) + this video (25%).
Extras up to 10/10: CI pipeline (+0.5), Terraform (+0.5), API on Kubernetes (+1). Show all three on screen.

## Already deployed (29 Nov): skip section 0, it is only needed to rebuild from zero
| What | Where |
|---|---|
| Frontend | https://stnotesdarius29.z43.web.core.windows.net/ |
| API (Container Apps) | https://notes-api.yellowpond-279f6e16.spaincentral.azurecontainerapps.io/api/message |
| API (Kubernetes) | http://158.158.174.0/api/notes |
| Resource group | `rg-notes-darius29` (region `spaincentral`) |
| Pipeline | https://github.com/Dariusan3/cloud-assignment-osadici-darius-bogdan/actions |

Terminal commands to show on camera (run from the repo root):
```bash
kubectl -n notes get pods,svc,hpa
set -a; . ./.env; set +a
export TF_VAR_pg_admin_password="$PG_ADMIN_PASSWORD" ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
terraform -chdir=infra/terraform plan      # "No changes"
```
Don't show the `.env` file on screen: it holds the database password.

**After grading:** `az group delete -n rg-notes-darius29 --yes --no-wait`

## 0. Runbook before recording (~40 min, most of it waiting for Azure)
Run from the repo root. Pick a SUFFIX once and keep it (lowercase letters/digits, e.g. `dar42`).

```bash
# tools (once)
brew install azure-cli hashicorp/tap/terraform
az login
docker login

# 1. image with the latest API code (edit + TLS fix), built for Azure's amd64 machines
export DOCKERHUB_USER=<you> SUFFIX=dar42 LOCATION=spaincentral
export PG_ADMIN_PASSWORD='<strong password>' TF_VAR_pg_admin_password="$PG_ADMIN_PASSWORD"
docker build --platform linux/amd64 --build-arg VERSION=1.0 -t $DOCKERHUB_USER/notes-api:1.0 ./api
docker push $DOCKERHUB_USER/notes-api:1.0

# 2. all Azure resources with Terraform, AKS included (10-15 min)
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
cd infra/terraform
terraform init
terraform apply -var suffix=$SUFFIX -var location=$LOCATION -var dockerhub_user=$DOCKERHUB_USER -var create_aks=true
cd ../..
# region/policy error -> change LOCATION (this subscription allows spaincentral, germanywestcentral, polandcentral, switzerlandnorth, italynorth)
# AKS size error -> list allowed sizes: az vm list-skus -l $LOCATION --size Standard_D2 -o table

# 3. frontend to the static website
npm --prefix web ci && npm --prefix web run build
echo "window.APP_CONFIG = { apiUrl: \"$(terraform -chdir=infra/terraform output -raw api_url)\" };" > web/dist/config.js
az storage blob upload-batch --account-name stnotes$SUFFIX -s web/dist -d '$web' --overwrite
terraform -chdir=infra/terraform output web_url     # open it: add / edit / delete a note

# 4. API on Kubernetes (the cluster already exists, the script only deploys)
./scripts/deploy-aks.sh                              # prints http://<IP>/api/message

# 5. CI/CD can deploy: GitHub identity without password (OIDC)
RG=rg-notes-$SUFFIX
az identity create -g $RG -n id-github-notes -o none
az identity federated-credential create -g $RG --identity-name id-github-notes -n github-main \
  --issuer https://token.actions.githubusercontent.com \
  --subject "$(gh api repos/Dariusan3/cloud-assignment-osadici-darius-bogdan/actions/oidc/customization/sub -q .sub_claim_prefix):ref:refs/heads/main" \
  --audiences api://AzureADTokenExchange -o none
az role assignment create --role Contributor --assignee-principal-type ServicePrincipal \
  --assignee-object-id $(az identity show -g $RG -n id-github-notes --query principalId -o tsv) \
  --scope $(az group show -n $RG --query id -o tsv) -o none
gh secret set DOCKERHUB_TOKEN          # paste a Docker Hub access token
gh variable set DOCKERHUB_USERNAME -b $DOCKERHUB_USER
gh variable set AZURE_CLIENT_ID -b $(az identity show -g $RG -n id-github-notes --query clientId -o tsv)
gh variable set AZURE_TENANT_ID -b $(az account show --query tenantId -o tsv)
gh variable set AZURE_SUBSCRIPTION_ID -b $ARM_SUBSCRIPTION_ID
gh variable set AZURE_RESOURCE_GROUP -b $RG
gh variable set CONTAINER_APP_NAME -b notes-api
gh variable set AKS_CLUSTER_NAME -b aks-notes-$SUFFIX
gh workflow run ci && gh run watch     # all 4 jobs green; /api/message now shows the commit SHA
```

Open these tabs before recording: portal (resource group), frontend URL, `<API>/api/message`,
GitHub Actions (the green run), terminal with `kubectl -n notes get pods,svc,hpa`, VS Code on `infra/terraform/main.tf`.

**After grading:** `az group delete -n rg-notes-$SUFFIX --yes --no-wait` (deletes everything, also the identity;
`terraform destroy` would refuse because of the identity created outside Terraform).

## 1. Show it working (1.5 min)
- Azure portal, resource group: point at the resources (storage account = frontend, Container App = API,
  PostgreSQL server = managed resource, AKS cluster = API on Kubernetes).
- Open the frontend URL: add a note, **edit it** (✎ or double-click), pin it, delete one, reload: it persists.
  Toggle dark mode; point at the footer: "API online" and the version = commit SHA.
- Open `<API>/api/message`: shows the version.
- Container App → Containers/Revisions: image `docker.io/<you>/notes-api:<sha>`, ingress target port 8080,
  env vars and the secret `db-url` (value hidden).
- *Say:* "the frontend is just static files; all the logic is in the API; the only state is in Postgres."

## 2. Explain the design (2 min)
- **Service models:** Postgres is PaaS (provider patches it); Container Apps is a container/PaaS model (I manage app + image, not the OS); Blob static website needs no server at all; AKS is in between: Azure runs the control plane, I manage the workloads (and pay for the nodes).
- **Shared responsibility:** Azure keeps the platform running; I own the app, DB access (firewall = only Azure services, strong password) and secrets. Capital One's breach was a misconfiguration, not a cloud failure.
- **Why a container:** the image packs Node and dependencies, so it runs the same on my laptop, in compose, in Container Apps and on Kubernetes: the same image in 4 places.
- **Dockerfile choices:** multi-stage, alpine, no dev deps, non-root, cache-friendly order, pinned tags.
- **12-factor:** config via env vars, stateless API (state in Postgres), logs to stdout.
- **How services find each other:** locally by compose service name (`db`); in the cloud by public URL / DNS host name of the managed DB, never IPs, because containers are replaced.
- **CORS:** the frontend and the API are on different domains, so the API only allows the frontend's origin (`CORS_ORIGIN`).

## 3. The extras (1.5-2 min)
- **CI/CD (GitHub Actions):** show a green run. *Say:* "on every push: checks (API, frontend build,
  Terraform validate, Kubernetes manifests), then build the images; on main it pushes the image tagged
  with the commit SHA and updates the Container App → new revision; and a rolling update on AKS.
  Login to Azure uses OIDC, so there is no Azure password stored in GitHub."
- **Terraform:** open `infra/terraform/main.tf`. *Say:* "the same infrastructure as code: Postgres, firewall
  rule, storage static website, Container Apps with the DB URL as a secret, optional AKS. `terraform plan`
  shows what will change before it happens; it's repeatable and `terraform destroy` removes everything.
  The password comes from an env var, the state file is git-ignored because it contains it."
  If you deployed with Terraform, run `terraform plan` on camera: it should say *No changes* (the cloud matches the code).
- **Kubernetes (AKS):** terminal: `kubectl -n notes get pods,svc,hpa`, then open `http://<IP>/api/notes`:
  same notes as the frontend → same managed database. *Say:* "2 replicas, rolling update with
  maxUnavailable 0 so no downtime, readiness probe on `/readyz` so traffic only goes to pods that reach the DB,
  liveness on `/livez`, resource limits, non-root, autoscaler 2-5 pods. The password is in a Kubernetes Secret."
  Optional: `kubectl -n notes delete pod <one>` and show it comes back (self-healing).

## 4. Reflection (1.5 min)
- What was hardest (e.g. CORS between the storage URL and the API, DB TLS requirement, regions/policies on a student subscription,
  mixed content: an HTTPS page can't call the AKS API over plain HTTP, so the frontend stays on Container Apps).
- Security limits I know about: there is no login, so anyone with the URL can add/edit/delete notes (fine for a demo board, in production: Entra ID / Container Apps authentication and an owner column). The API does verify the DB's TLS certificate, so the connection can't be intercepted.
- What I would do differently in production: private networking for the DB instead of "allow Azure services", Key Vault for secrets, managed identity, remote Terraform state (storage account backend), an Ingress with TLS on AKS, separate environments.
- Cost awareness: scale-to-zero on the API in Container Apps; the DB and the AKS node run 24/7, so delete the resource group after grading.
- When Kubernetes is worth it vs Container Apps: for one small API Container Apps is simpler and cheaper; Kubernetes pays off with many services and when you need fine control of rollouts/autoscaling/networking. Release strategies from session 2: recreate, rolling (what my Deployment does), blue-green, canary (Container Apps can split traffic between revisions).
