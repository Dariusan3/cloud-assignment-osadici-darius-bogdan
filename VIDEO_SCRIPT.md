# Video outline (explanation + reflection, ~6-7 min)

Graded 25%: explain what you built and why, and reflect. Speak it in your own words; show the real cloud while you talk.
Grading map: base 9/10 = app works (50%) + good practices (25%) + this video (25%).
Extras up to 10/10: CI pipeline (+0.5), Terraform (+0.5), API on Kubernetes (+1). Show all three on screen.

**Before recording:** deploy (Terraform or `deploy-azure.sh`), run `deploy-aks.sh`, push one commit to `main`
so the pipeline is green, open the tabs: portal resource group, frontend, `<API>/api/message`,
GitHub Actions run, terminal with `kubectl`, VS Code on `infra/terraform/main.tf`.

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
