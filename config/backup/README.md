![Jenkins](https://img.shields.io/badge/Jenkins-CI-blue?logo=jenkins)
![ArgoCD](https://img.shields.io/badge/ArgoCD-CD-orange?logo=argo)
![Kubernetes](https://img.shields.io/badge/Kubernetes-GitOps-blue?logo=kubernetes)
![Docker](https://img.shields.io/badge/Docker-Desktop-2496ED?logo=docker)
![Vagrant](https://img.shields.io/badge/Vagrant-Virtualization-1563FF?logo=vagrant)
![Terraform](https://img.shields.io/badge/Terraform-Infrastructure-7B42BC?logo=terraform)
![Nexus](https://img.shields.io/badge/Nexus-Repository-1B1C1D?logo=sonatype)
![SonarQube](https://img.shields.io/badge/SonarQube-Security-4E9BCD?logo=sonarqube)
![Postgres](https://img.shields.io/badge/PostgreSQL-Database-336791?logo=postgresql)
![Vault](https://img.shields.io/badge/Vault-Secrets-FF0000?logo=vault)
![Prometheus](https://img.shields.io/badge/Prometheus-Monitoring-E6522C?logo=prometheus)
![Thanos](https://img.shields.io/badge/Thanos-HA_Metrics-7B42BC?logo=prometheus)
![Grafana](https://img.shields.io/badge/Grafana-Dashboard-F46800?logo=grafana)
![MinIO](https://img.shields.io/badge/MinIO-Object_Storage-C72E49?logo=minio)
![Artemis](https://img.shields.io/badge/ActiveMQ_Artemis-Message_Broker-D22128?logo=apache&logoColor=white)
[![LinkedIn](https://img.shields.io/badge/Connect-LinkedIn-0A66C2?logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)

This repository provides a ready-to-use **Full-Stack Local DevOps, GitOps & Observability** ecosystem. It integrates an automated CI/CD pipeline using **Jenkins**, static application security testing (SAST) with **SonarQube**, local database management (**PostgreSQL + pgAdmin 4**), **HashiCorp Vault** for centralized secrets management, **HashiCorp Terraform** for infrastructure automation, long-term HA metrics storage with **Prometheus + Thanos + MinIO + Grafana**, a local artifact registry via **Sonatype Nexus 3** with a **3-Tier Binary Cache**, and automated Kubernetes deployments via **ArgoCD** following the **App of Apps** pattern.

All web UIs—across both Docker Compose and Kubernetes namespaces—are unified behind **Ingress-Nginx** using clean `.local` domains.

---

## 🏗️ Architecture & Ecosystem

This project applies **Separation of Concerns**, dividing workloads between local Docker Compose services and Kubernetes deployments while unifying access through a single Ingress controller:

### 1. Core Services (Docker Compose + Kubernetes Ingress Bridge)
- **Jenkins (`http://jenkins.local` / `http://localhost:8080`):** Orchestrates automated CI/CD pipelines (checkout, SonarQube SAST analysis, unit testing, Docker image build & promotion, and Helm values updates).
- **SonarQube (`http://sonarqube.local` / `http://localhost:9002`):** Enforces code quality and security gates (`node-app-backend`). Automatically configured during setup with custom credentials and a static token (`jenkins-token-fixed`) saved to `.env` and synced to Vault.
- **Sonatype Nexus 3 (`http://nexus.local` / `http://localhost:8082`):** Hosts the `raw-binaries` repository (`docker-24.0.9.tgz`, `buildx-v0.14.0.linux-amd64`, `kubectl`, `argocd-linux-amd64`, `sonar-scanner-cli-5.0.1.3006-linux.zip`, `terraform_1.9.0_linux_amd64.zip`) backed by a 3-Tier Binary Cache (`bin/` -> local Nexus -> Downloads/Internet).
- **PostgreSQL (`localhost:5432`):** Relational database backend for application workloads.

### 2. Kubernetes Services (`docker-desktop`)
- **Ingress-Nginx Controller (`ingress-nginx` namespace):** Routes all local hostnames (`jenkins.local`, `nexus.local`, `sonarqube.local`, `argocd.local`, `pgadmin.local`, `vault.local`, `thanos.local`, `grafana.local`, `minio.local`) to both Kubernetes services and Docker Compose host ports via `host.docker.internal` endpoints.
- **ArgoCD (`argocd` namespace — `http://argocd.local`):** Lightweight GitOps continuous delivery controller managing `k8s/argocd/` and synchronizing workloads into `dev-apps`, `staging-apps`, and `prod-apps`.
- **HashiCorp Vault (`vault` namespace — `http://vault.local` / `http://localhost:8200`):** Deployed with persistent storage (`1Gi`), automatically initialized/unsealed via `vault-keys.json` (with `.env` JSON backup recovery), and pre-seeded with all service credentials under KV v2 (`secret/`).
- **pgAdmin 4 (`monitoring` namespace — `http://pgadmin.local` / `http://localhost:8081`):** Web GUI for managing PostgreSQL.
- **Observability Stack (`monitoring` namespace):**
  - **MinIO (`http://minio.local`):** S3-compatible object storage (`thanos` bucket) initialized via `minio-create-bucket` Job with `MINIO_BROWSER_REDIRECT_URL` configured to prevent console redirect loops.
  - **Kube-Prometheus Stack (`kube-prom`):** Prometheus with Thanos sidecar integration and **Grafana (`http://grafana.local`)**.
  - **Thanos (`thanos`):** Deployed with Query (`http://thanos.local`), StoreGateway, and Compactor components backed by MinIO object storage.

---

## 📂 Repository Structure

```text
📦 npm
 ┣ 📜 Jenkinsfile                     # Multi-environment CI/CD pipeline script
 ┣ 📂 bin                             # Cached Linux binaries uploaded to Nexus raw-binaries
 ┣ 📂 config                          # Local Docker Compose & Jenkins build definitions
 ┃ ┣ 📜 docker-compose.yml            # Jenkins, PostgreSQL, Nexus, SonarQube stack
 ┃ ┣ 📜 Dockerfile.win                # Jenkins Dockerfile for Windows Host workflow
 ┃ ┣ 📜 Dockerfile.linux              # Jenkins Dockerfile for Linux Host workflow
 ┃ ┗ 📜 prometheus.yml                # Prometheus configuration reference
 ┣ 📂 k8s
 ┃ ┣ 📂 argocd                        # ArgoCD values, Ingress, and Application manifests
 ┃ ┃ ┣ 📜 argocd-values.yaml
 ┃ ┃ ┣ 📜 argocd-ingress.yaml
 ┃ ┃ ┗ 📜 application.yaml
 ┃ ┣ 📂 compose-ingress               # Auto-generated K8s Service/Endpoints/Ingress for Compose
 ┃ ┃ ┗ 📜 docker-compose-ingress.yaml
 ┃ ┣ 📂 helm-chart                    # Application Helm Chart (dev, staging, prod values)
 ┃ ┃ ┣ 📂 templates
 ┃ ┃ ┣ 📜 Chart.yaml
 ┃ ┃ ┣ 📜 values-dev.yaml
 ┃ ┃ ┣ 📜 values-staging.yaml
 ┃ ┃ ┗ 📜 values-prod.yaml
 ┃ ┣ 📂 monitoring                    # Auto-generated manifests by install.ps1 (Phase 8)
 ┃ ┃ ┣ 📜 minio-stack.yaml
 ┃ ┃ ┣ 📜 thanos-objstore-secret.yaml
 ┃ ┃ ┣ 📜 prom-values.yaml
 ┃ ┃ ┣ 📜 thanos-values.yaml
 ┃ ┃ ┗ 📜 monitoring-ingress.yaml
 ┃ ┣ 📜 pgadmin-ingress.yaml          # Auto-generated Ingress for pgAdmin 4
 ┃ ┗ 📜 vault-ingress.yaml            # Auto-generated Ingress for HashiCorp Vault UI
 ┣ 📂 scripts
 ┃ ┣ 📂 bash                          # Linux / Vagrant setup & teardown scripts
 ┃ ┃ ┣ 📜 install.sh
 ┃ ┃ ┣ 📜 teardown.sh
 ┃ ┃ ┗ 📜 Vagrantfile
 ┃ ┗ 📂 powershell                    # Unified Windows PowerShell automation scripts
 ┃   ┣ 📜 install.ps1                 # Master installer (Phases 0–9)
 ┃   ┗ 📜 uninstall.ps1               # Master uninstaller + Scale-Down/Up Hibernate mode
 ┣ 📂 src                             # Node.js application source & unit tests
 ┣ 📜 .env                            # Environment variables, credentials & local hostnames
 ┗ 📜 vault-keys.json                 # Auto-generated Vault unseal key & root token
```

---

## ⚙️ Environment Variables (`.env` Setup)

Create a `.env` file in the project root (`npm/.env`) before running `install.ps1`:

```env
# --- Jenkins Workspace & Credentials ---
LOCAL_PROJECT_PATH=C:/Users/evoel/Downloads/labs_dedi/npm
WORKSPACE_NAME=npm-cicd
WORKSPACE_DIR=/var/jenkins_home/workspace/npm-cicd
JENKINS_USER=jenkins
JENKINS_PASSWORD=P4ssw0rdJenk!ns

# --- Docker Hub Credentials ---
DOCKER_USER=ku12nia
DOCKER_PASS=[YOUR_DOCKER_PAT]

# --- Database & PGAdmin ---
POSTGRES_PASSWORD=pg-local
PGADMIN_EMAIL=dedimk.devops@gmail.com
PGADMIN_PASSWORD=pgadmin-local

# --- Nexus Artifactory ---
NEXUS_PASSWORD=P4ssw0rdNexus

# --- SonarQube ---
SONAR_TOKEN=squ_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
SONAR_PASSWORD=Kul!kS0narLocal

# --- ArgoCD & Grafana ---
ARGOCD_PASSWORD=P4ssw0rdArgoCD
GRAFANA_PASSWORD=P4ssw0rdGrafana

# --- Artemis ---
ARTEMIS_USER=admin
ARTEMIS_PASSWORD=artemisadmin

# --- Kubernetes & Monitoring Stack ---
KUBE_CONTEXT=docker-desktop
NAMESPACE=monitoring

# --- MinIO Object Storage (Kubernetes Monitoring Backend) ---
MINIO_ROOT_USER=admin
MINIO_ROOT_PASSWORD=password123
MINIO_BUCKET=thanos
MINIO_MEM_REQUEST=256Mi
MINIO_MEM_LIMIT=512Mi
MINIO_IMAGE=pgsty/minio:latest
MINIO_CLI_IMAGE=amazon/aws-cli:latest

# --- Prometheus HA & Resource Limits ---
PROM_REPLICAS=1
PROM_RETENTION=6h
PROM_CPU_REQUEST=250m
PROM_CPU_LIMIT=500m
PROM_MEM_REQUEST=512Mi
PROM_MEM_LIMIT=1Gi

# --- Thanos Components ---
THANOS_IMAGE_REGISTRY=quay.io
THANOS_IMAGE_REPO=thanos/thanos
THANOS_IMAGE_TAG=v0.37.2
THANOS_QUERY_MEM_REQUEST=128Mi
THANOS_QUERY_MEM_LIMIT=256Mi
THANOS_STORE_MEM_REQUEST=512Mi
THANOS_STORE_MEM_LIMIT=1Gi
THANOS_COMPACTOR_MEM_REQUEST=128Mi
THANOS_COMPACTOR_MEM_LIMIT=256Mi

# --- Local Ingress Domains ---
HOST_JENKINS=jenkins.local
HOST_NEXUS=nexus.local
HOST_SONARQUBE=sonarqube.local
HOST_ARGOCD=argocd.local
HOST_PGADMIN=pgadmin.local
HOST_VAULT=vault.local
HOST_THANOS=thanos.local
HOST_GRAFANA=grafana.local
HOST_MINIO=minio.local

# --- Helm Release Names ---
RELEASE_MINIO=minio
RELEASE_PROM=kube-prom
RELEASE_THANOS=thanos

# --- Webhook Proxy (Smee.io) ---
WEBHOOK_PROXY_URL=https://smee.io/SXA0wgagJl6hvkFk
```

*(Note: `install.ps1` also automatically parses optional Telegram Bot tokens, `chatId`, and backup Vault JSON blocks if included in `.env`.)*

---

## 🚀 Step-by-Step Installation

### Option A: Windows Host (PowerShell + Docker Desktop) — Recommended
Ensure **Docker Desktop** and its built-in **Kubernetes** cluster are running, then open **PowerShell as Administrator**:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. Full Idempotent Setup (CI/CD, GitOps, Vault, SonarQube & Observability Stack)
.\scripts\powershell\install.ps1

# 2. Optional Flags:
.\scripts\powershell\install.ps1 -CleanVault      # Force reset & re-initialize HashiCorp Vault
.\scripts\powershell\install.ps1 -SkipMonitoring  # Deploy CI/CD & GitOps stack only
```

#### Installation Phases (`install.ps1`):
- **Phase 0:** Loads `.env`, validates `docker`, `kubectl`, `helm`, and verifies the 3-Tier Binary Cache (`bin/`).
- **Phase 1:** Fixes volume permissions (`npm_jenkins_home`, `nexus_data`) and starts Docker Compose services (`config/docker-compose.yml`).
- **Phase 2:** Waits for Nexus 3 REST API, configures admin credentials, creates `raw-binaries`, and uploads cached binaries.
- **Phase 3:** Validates Kubernetes context (`docker-desktop`), installs `ingress-nginx`, and configures the **Docker Compose Ingress Bridge** (`jenkins.local`, `nexus.local`, `sonarqube.local`).
- **Phase 4:** Deploys lightweight ArgoCD, sets admin password from `.env`, and exposes `http://argocd.local`.
- **Phase 5:** Deploys `pgadmin4` into the `monitoring` namespace and exposes `http://pgadmin.local`.
- **Phase 6:** Deploys HashiCorp Vault, initializes/unseals via `vault-keys.json`, enables KV v2 (`secret/`), syncs all credentials, and exposes `http://vault.local`.
- **Phase 7:** Configures SonarQube password, creates `node-app-backend`, generates `jenkins-token-fixed`, updates `.env`, and syncs to Vault.
- **Phase 8:** Generates manifests in `k8s/monitoring/`, deploys MinIO + bucket job, `kube-prom`, `thanos`, and `monitoring-ingress`.
- **Phase 9:** Automatically registers all `.local` domains into `C:\Windows\System32\drivers\etc\hosts` and flushes DNS.

### Option B: Vagrant Workflow (Linux VM)
```bash
cd scripts/bash
vagrant up
vagrant ssh
sudo su
cd /workspace/scripts/bash
sed -i -e 's/\r$//' install.sh
./install.sh
```

---

## 🌐 Accessing Services & Auto-Seeded Credentials

| Service                | Ingress URL                     | Fallback Direct URL     | Configured Credentials (.env)
| ---------------------- | ------------------------------- | ----------------------- | :----------------------------------------
| **Jenkins**            | `http://jenkins.local`          | `http://localhost:8080` | User: `JENKINS_USER` / Pass: `JENKINS_PASSWORD`
| **Nexus 3**            | `http://nexus.local`            | `http://localhost:8082` | User: `admin` / Pass: `NEXUS_PASSWORD`
| **SonarQube**          | `http://sonarqube.local`        | `http://localhost:9002` | User: `admin` / Pass: `SONAR_PASSWORD`
| **ArgoCD UI**          | `http://argocd.local`           | —                       | User: `admin` / Pass: `ARGOCD_PASSWORD`
| **pgAdmin 4**          | `http://pgadmin.local`          | `http://localhost:8081` | User: `PGADMIN_EMAIL` / Pass: `PGADMIN_PASSWORD`
| **HashiCorp Vault**    | `http://vault.local`            | `http://localhost:8200` | Root Token in `vault-keys.json` & terminal
| **Grafana UI**         | `http://grafana.local`          | —                       | User: `admin` / Pass: `GRAFANA_PASSWORD`
| **Thanos Query UI**    | `http://thanos.local`           | —                       | DS: `http://thanos-query.monitoring.svc.cluster.local:9090`
| **MinIO Console**      | `http://minio.local`            | —                       | User: `MINIO_ROOT_USER` / Pass: `MINIO_ROOT_PASSWORD`
| **PostgreSQL**         | —                               | `localhost:5432`        | User: `postgres` / Pass: `POSTGRES_PASSWORD`
| **Node.js App (Dev)**  | `http://node-app-dev.local`     | —                       | Public endpoint (Namespace: `dev-apps`)
| **Node.js App (Stg)**  | `http://node-app-staging.local` | —                       | Public endpoint (Namespace: `staging-apps`)
| **Node.js App (Prod)** | `http://node-app-prod.local`    | —                       | Public endpoint (Namespace: `prod-apps`)

> **💡 Tip (Connecting Kubernetes pgAdmin to Docker PostgreSQL):** Because pgAdmin runs inside **Kubernetes** while PostgreSQL runs on **Docker Desktop**, standard `localhost` or `127.0.0.1` inside pgAdmin will result in a `Connection Refused` error. Use `host.docker.internal` (or your host machine's local IPv4 address from `ipconfig`) as the Host name/address when adding the server in pgAdmin.

---

## 🔐 Automated Vault Secrets Structure

`install.ps1` populates HashiCorp Vault (`secret/`) with the following paths:

```text
secret/
 ┣ 📂 database/postgres        -> { username, password }
 ┣ 📂 pgadmin                  -> { admin_email, admin_password }
 ┣ 📂 minio                    -> { root_user, root_password }
 ┣ 📂 artemis                  -> { admin_user, admin_password }
 ┣ 📂 nexus                    -> { admin_user, admin_password }
 ┣ 📂 argocd                   -> { admin_user, admin_password }
 ┣ 📂 sonarqube                -> { url, password, token }
 ┣ 📂 grafana                  -> { admin_user, admin_password, url }
 ┗ 📂 jenkins/
   ┣ 📜 admin                  -> { admin_user, admin_password }
   ┣ 📜 github                 -> { username, token }
   ┣ 📜 dockerhub              -> { username, password }
   ┣ 📜 telegram               -> { bot_token, chat_id }
   ┗ 📜 github-webhook         -> { repo_url, webhook_proxy_url }
```

---

## 🛠️ Hibernate (Scale-Down / Scale-Up) & Full Cleanup

`uninstall.ps1` supports both **zero-data-loss hibernation** (to free up RAM/CPU while keeping PVCs, MinIO buckets, Vault storage, and Docker volumes intact) and **full teardown**:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. Hibernate Lab (Scale all K8s pods to 0 & stop Compose containers; preserves all data/PVCs)
.\scripts\powershell\uninstall.ps1 -ScaleDown

# 2. Wake Up Lab (Scale K8s pods back up in dependency order & start Compose containers)
.\scripts\powershell\uninstall.ps1 -ScaleUp
# Note: Re-run .\scripts\powershell\install.ps1 after -ScaleUp if Vault requires auto-unseal.

# 3. Partial or Full Cleanup (Preserves Docker volumes & Terraform CLI)
.\scripts\powershell\uninstall.ps1 -OnlyArgoSamples  # Remove ArgoCD sample apps only
.\scripts\powershell\uninstall.ps1 -KeepMonitoring   # Keep Prometheus/Thanos/Grafana & pgAdmin
.\scripts\powershell\uninstall.ps1 -KeepIngress      # Keep ingress-nginx controller
.\scripts\powershell\uninstall.ps1                   # Full cleanup of all K8s & Compose resources
```

#### Cleanup Phases (`uninstall.ps1`):
- **Phase 0:** Loads `.env` to resolve context, namespace, Compose project, and Helm release names.
- **Phase 1:** Strips ArgoCD finalizers and deletes `argocd`, sample app namespaces (`dev-apps`, `staging-apps`, `prod-apps`), and ArgoCD CRDs.
- **Phase 2:** Uninstalls HashiCorp Vault (including webhooks & cluster roles), legacy pgAdmin, and Artemis.
- **Phase 3:** Uninstalls `thanos`, `kube-prom`, `minio`, `pgadmin`, PVCs, `monitoring` namespace, and `monitoring.coreos.com` CRDs (unless `-KeepMonitoring` is passed).
- **Phase 4:** Uninstalls `ingress-nginx` (unless `-KeepIngress` is passed).
- **Phase 5:** Deletes local temporary files (`vault-keys.json`, `argo-patch.json`) and generated manifests (`k8s/monitoring/`, `k8s/compose-ingress/`, `k8s/pgadmin-ingress.yaml`, `k8s/vault-ingress.yaml`).
- **Phase 6:** Stops and removes Docker Compose containers (`config/docker-compose.yml`) while preserving persistent data volumes.

---

## 🔧 Troubleshooting & Operations Guide

### 1. Optimizing VmmemWSL Memory & Disk Usage
Running JVM workloads (Jenkins, SonarQube, Nexus) alongside Kubernetes, Prometheus, and Thanos locally can cause WSL2 memory pressure, high disk utilization, or Kubernetes API (`127.0.0.1:6443`) TLS handshake timeouts. Create or update `C:\Users\<USER>\.wslconfig` to cap resource consumption:

```toml
[wsl2]
memory=6GB
processors=4
swap=1GB
pageReporting=true
autoMemoryReclaim=gradual
```

*(Apply changes by running `wsl --shutdown` in PowerShell and restarting Docker Desktop.)*

---

### 2. Local DNS Resolution & Windows `hosts` Configuration
If local `.local` domains (`node-app-dev.local`, `node-app-staging.local`, `node-app-prod.local`, `argocd.local`, `grafana.local`) fail to resolve or `ipconfig /flushdns` returns `The requested operation requires elevation`, update the Windows `hosts` file using an elevated shell:

1. **Open PowerShell as Administrator:**
   * Press **`Win + X`** and select **Terminal (Admin)** or **Windows PowerShell (Admin)**, then approve the UAC prompt.
2. **Append all environment domains and flush the DNS cache:**
   ```powershell
   Add-Content -Path "C:\Windows\System32\drivers\etc\hosts" -Value "`n127.0.0.1 node-app-dev.local`n127.0.0.1 node-app-staging.local`n127.0.0.1 node-app-prod.local"
   ipconfig /flushdns
   ```

---

### 3. Automated Vault Re-initialization & Unseal
If Vault pods restart, `install.ps1` automatically reads `vault-keys.json` (or the backup JSON configured in `.env`) to unseal the vault.

* **Force Reset Vault:** Run the following command to cleanly wipe and re-initialize Vault without manual namespace patching:
  ```powershell
  .\scripts\powershell\install.ps1 -CleanVault
  ```

---

### 4. Registering & Managing Multi-Environment Argo CD Applications (`k8s/argocd/application.yaml`)
Do **not** apply Helm values files directly via `kubectl apply -f k8s/helm-chart/values-dev.yaml` (which fails because values files are not Kubernetes manifests) or deploy manually via `helm upgrade --install` if you want Argo CD to manage and track the workload.

* **Register All Environments (`dev`, `staging`, `prod`):**
  ```powershell
  kubectl apply -f k8s/argocd/application.yaml
  ```
* **Branch-to-Environment Mapping:** Each Argo CD `Application` tracks its own Git branch:
  * `node-app-dev` → branch `dev` (`values-dev.yaml` → namespace `dev-apps`)
  * `node-app-staging` → branch `staging` (`values-staging.yaml` → namespace `staging-apps`)
  * `node-app-prod` → branch `main` (`values-prod.yaml` → namespace `prod-apps`)
* **Note on Finalizer Warning:** The warning `metadata.finalizers: "resources-finalizer.argocd.argoproj.io"` is benign and expected—it ensures Argo CD cascades resource deletion cleanly when an `Application` object is removed.
* **Clean Up Manual Helm Releases Before Syncing:** If an environment was previously deployed manually using `helm install`, uninstall it first so Argo CD can take ownership cleanly:
  ```powershell
  helm uninstall node-app-dev -n dev-apps
  ```

---

### 5. Resolving Argo CD `ComparisonError`, `404 Not Found` Ingress & `ImagePullBackOff`

* **`ComparisonError: unable to resolve 'staging' / 'main' to a commit SHA: revision not found`:**
  Argo CD reports `Sync Status: Unknown` if the target Git branch does not exist on GitHub yet. Create and push the missing branches from `dev`:
  ```powershell
  git checkout dev && git pull origin dev
  git checkout -B staging && git push -u origin staging
  git checkout -B main && git push -u origin main
  git checkout dev
  ```

* **`404 Not Found` (nginx) on `*.local` Domains:**
  1. Ensure `service.type` is set to `ClusterIP`, `ingress.enabled` is `true`, and YAML list indentation under `ingress.hosts` (`- host:` and `- path:`) is properly aligned in both `values-*.yaml` and `k8s/helm-chart/templates/ingress.yaml`.
  2. Verify that the `Ingress` resource is created and bound to `localhost`:
     ```powershell
     kubectl get ingress,svc -n dev-apps
     kubectl get ingress,svc -n staging-apps
     kubectl get ingress,svc -n prod-apps
     ```

* **`Health Status: Degraded` / `ImagePullBackOff` on `staging` or `prod`:**
  Check which image tag the pod is trying to pull:
  ```powershell
  kubectl describe pod -l app=node-app -n staging-apps | findstr /C:"Image:" /C:"Failed"
  ```
  Ensure `image.tag` in `values-staging.yaml` (on branch `staging`) and `values-prod.yaml` (on branch `main`) points to a valid tag pushed to Docker Hub (`ku12nia/nodejs`, e.g., `58-staging` and `59-prod`).

* **Force Immediate Argo CD Sync (Skip 3-Minute Polling Interval):**
  ```powershell
  kubectl patch application node-app-dev -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  kubectl patch application node-app-staging -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  kubectl patch application node-app-prod -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  ```

---

### 6. Offline Mitigation & Local Artifactory (Nexus)
To prevent network timeouts during Jenkins image builds, `install.ps1` uses the Nexus REST API to provision the `raw-binaries` repository and automatically uploads cached Linux binaries from `bin/` (`kubectl`, `docker-24.0.9.tgz`, `buildx`, `argocd`, `sonar-scanner-cli`, `terraform`).

---

### 7. CI/CD Strategy: Image Promotion & Multi-Environment
To maintain production stability, the Jenkins pipeline follows the **Build Once, Deploy Anywhere** pattern:

* **Dev Environment (`branch: dev` — `http://node-app-dev.local`):** Checks out source code, runs unit tests, executes SonarQube SAST scan, builds the Docker image (e.g., `64-dev`), pushes to Docker Hub, and updates `values-dev.yaml`.
* **Staging Environment (`branch: staging` — `http://node-app-staging.local`):** **No rebuilds allowed.** Accepts `IMAGE_TAG_TO_PROMOTE`, re-tags the verified image (e.g., `58-staging`), and updates `values-staging.yaml`.
* **Production Environment (`branch: main` — `http://node-app-prod.local`):** **No rebuilds allowed.** Re-tags the verified image (e.g., `59-prod`) and updates `values-prod.yaml`, gated by a manual **Approval Gate**.

---

### 8. Resetting Jenkins Build Counter
To clear build history and reset build numbering back to `#1` (`01-dev`), open **Jenkins -> Manage Jenkins -> Script Console** and run:

```groovy
def job = Jenkins.instance.getItem("npm-cicd")
job.builds.each { it.delete() }
job.nextBuildNumber = 1
job.saveNextBuildNumber()
println "Build history cleared. Next build will start at #1"
```

---

### 9. Docker & WSL2 System Maintenance
```powershell
# Reset WSL2 networking if Docker Desktop encounters SSL/API timeouts
wsl --shutdown

# Clean unused dangling images/containers (omit --volumes to keep persistent data)
docker system prune -a
```

---

## 🛠️ Git Version Control Guide

### Initial Git Setup & Standard Workflow
```bash
git config --global user.name "Dedi Mohammad Kurnia"
git config --global user.email "dedimk.devops@gmail.com"

git status
git add .
git commit -m "feat(ci): refactor pipeline for multi-environment image promotion"
git push origin dev
```

### Clearing Windows Git Credential Conflicts
If Git pushes authenticate with a stale or cached account in Windows Credential Manager:
```powershell
cmdkey /delete:LegacyGeneric:target=git:https://github.com
echo "ghp_YOUR_NEW_TOKEN" | gh auth login --with-token
```

### Handling Accidental Credentials Exposure
If GitHub Push Protection blocks a commit containing sensitive values:
```bash
git reset --soft origin/main
git add .
git commit -m "fix(security): sanitize exposed secrets"
git push
```

### Resolving "Detached HEAD" Push Issues
If commits were made in a detached HEAD state (`fatal: You are not currently on a branch`):
```powershell
git checkout -b temp-dev
git push origin temp-dev:dev

# Switch back to local dev branch
git checkout dev
git pull origin dev
```

---

## 👨‍💻 Connect & Contribute

[![LinkedIn Profile](https://img.shields.io/badge/LinkedIn-Dedi_Mohammad_Kurnia-0A66C2?style=for-the-badge&logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)