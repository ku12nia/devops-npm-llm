![Jenkins](https://img.shields.io/badge/Jenkins-CI-blue?logo=jenkins)
![ArgoCD](https://img.shields.io/badge/ArgoCD-CD-orange?logo=argo)
![Kubernetes](https://img.shields.io/badge/Kubernetes-GitOps-blue?logo=kubernetes)
![Docker](https://img.shields.io/badge/Docker-Desktop-2496ED?logo=docker)
![Node.js](https://img.shields.io/badge/Node.js-Local_LLM-339933?logo=nodedotjs)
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

This repository provides a ready-to-use **Full-Stack Local DevOps, GitOps, Embedded AI & Observability** ecosystem. It integrates an automated CI/CD pipeline using **Jenkins**, static application security testing (SAST) with **SonarQube**, local database management (**PostgreSQL + pgAdmin 4**), **HashiCorp Vault** for centralized secrets management, **HashiCorp Terraform** for infrastructure automation, long-term HA metrics storage with **Prometheus + Thanos + MinIO + Grafana** (via `ServiceMonitor`), Kubernetes **Horizontal Pod Autoscaling (HPA + `metrics-server`)**, a local artifact registry via **Sonatype Nexus 3** with a **3-Tier Binary Cache**, and automated Kubernetes deployments via **ArgoCD** following the **App of Apps** pattern.

The sample application (`src/`) runs **Node.js + Express** with an embedded local LLM (**`node-llama-cpp` + `Qwen2.5-0.5B-Instruct`**) and native **Prometheus metrics (`prom-client`)**, all exposed behind **Ingress-Nginx** using clean `.local` domains.

---

## 🏗️ Architecture & Ecosystem

This project applies **Separation of Concerns**, dividing workloads between local Docker Compose services and Kubernetes deployments while unifying access through a single Ingress controller:

### 1. Core Services (Docker Compose + Kubernetes Ingress Bridge)
- **Jenkins (`http://jenkins.local` / `http://localhost:8080`):** Orchestrates automated CI/CD pipelines (checkout, SonarQube SAST analysis, unit testing, Docker image build & promotion, and Helm values updates).
- **SonarQube (`http://sonarqube.local` / `http://localhost:9002`):** Enforces code quality and security gates (`node-app-backend`). Automatically configured during setup with custom credentials and a static token (`jenkins-token-fixed`) saved to `.env` and synced to Vault.
- **Sonatype Nexus 3 (`http://nexus.local` / `http://localhost:8082`):** Hosts the `raw-binaries` repository (`docker-24.0.9.tgz`, `buildx-v0.14.0.linux-amd64`, `kubectl`, `argocd-linux-amd64`, `sonar-scanner-cli-5.0.1.3006-linux.zip`, `terraform_1.9.0_linux_amd64.zip`) backed by a 3-Tier Binary Cache (`bin/` -> local Nexus -> Downloads/Internet). Can also cache GGUF model artifacts for offline image builds.
- **PostgreSQL (`localhost:5432`):** Relational database backend for application workloads.

### 2. Kubernetes Services (`docker-desktop`)
- **Ingress-Nginx Controller (`ingress-nginx` namespace):** Routes all local hostnames (`jenkins.local`, `nexus.local`, `sonarqube.local`, `argocd.local`, `pgadmin.local`, `vault.local`, `thanos.local`, `grafana.local`, `minio.local`, and `node-app-*.local`) to both Kubernetes services and Docker Compose host ports via `host.docker.internal` endpoints.
- **Metrics-Server (`kube-system` namespace):** Installed and patched with `--kubelet-insecure-tls` during setup to provide pod/node CPU and memory metrics for `kubectl top` and Kubernetes **HorizontalPodAutoscaler (`autoscaling/v2`)**.
- **ArgoCD (`argocd` namespace — `http://argocd.local`):** Lightweight GitOps continuous delivery controller managing `k8s/argocd/` and synchronizing workloads into `dev-apps`, `staging-apps`, and `prod-apps` with `ignoreDifferences` (`/spec/replicas`) enabled so ArgoCD coexists cleanly with HPA scaling.
- **HashiCorp Vault (`vault` namespace — `http://vault.local` / `http://localhost:8200`):** Deployed with persistent storage (`1Gi`), automatically initialized/unsealed via `vault-keys.json` (with `.env` JSON backup recovery), and pre-seeded with all service credentials under KV v2 (`secret/`).
- **pgAdmin 4 (`monitoring` namespace — `http://pgadmin.local` / `http://localhost:8081`):** Web GUI for managing PostgreSQL.
- **Observability Stack (`monitoring` namespace):**
  - **MinIO (`http://minio.local`):** S3-compatible object storage (`thanos` bucket) initialized via `minio-create-bucket` Job.
  - **Kube-Prometheus Stack (`kube-prom`):** Prometheus with Thanos sidecar integration, cross-namespace `ServiceMonitor` discovery (`release: kube-prom`), and **Grafana (`http://grafana.local`)**.
  - **Thanos (`thanos`):** Deployed with Query (`http://thanos.local`), StoreGateway, and Compactor components backed by MinIO object storage.
- **Sample Node.js + Local LLM Application (`dev-apps`, `staging-apps`, `prod-apps`):**
  - Runs an embedded **Qwen2.5-0.5B-Instruct (Q4_K_M)** GGUF model in-process via `node-llama-cpp` (`GET /` web chat UI, `POST /ask` JSON inference endpoint) and exposes `/metrics` (`prom-client`) for Prometheus/Thanos scraping (`node_app_http_requests_total`, `node_app_ai_inference_duration_seconds`).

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
 ┃ ┃ ┗ 📜 application.yaml            # Multi-env Applications with HPA ignoreDifferences
 ┃ ┣ 📂 compose-ingress               # Auto-generated K8s Service/Endpoints/Ingress for Compose
 ┃ ┃ ┗ 📜 docker-compose-ingress.yaml
 ┃ ┣ 📂 helm-chart                    # Application Helm Chart (dev, staging, prod values)
 ┃ ┃ ┣ 📂 templates
 ┃ ┃ ┃ ┣ 📜 deployment.yaml           # Deployment with configurable compute resources
 ┃ ┃ ┃ ┣ 📜 service.yaml              # ClusterIP Service exposing named 'http' port
 ┃ ┃ ┃ ┣ 📜 ingress.yaml              # Ingress rules for *.local domains
 ┃ ┃ ┃ ┣ 📜 servicemonitor.yaml       # Prometheus Operator ServiceMonitor (/metrics)
 ┃ ┃ ┃ ┗ 📜 hpa.yaml                  # HorizontalPodAutoscaler (autoscaling/v2)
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
 ┣ 📂 src                             # Node.js + Local LLM (node-llama-cpp) + prom-client app
 ┃ ┣ 📜 Dockerfile                    # node:22-bookworm-slim + pre-baked Qwen2.5-0.5B GGUF
 ┃ ┣ 📜 index.js                      # Express server, Web UI, /ask LLM & /metrics endpoints
 ┃ ┣ 📜 index.test.js                 # Jest unit tests
 ┃ ┗ 📜 package.json                  # ESM ("type": "module") dependencies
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
HOST_APP_DEV=node-app-dev.local
HOST_APP_STAGING=node-app-staging.local
HOST_APP_PROD=node-app-prod.local

# --- Helm Release Names ---
RELEASE_MINIO=minio
RELEASE_PROM=kube-prom
RELEASE_THANOS=thanos

# --- Webhook Proxy (Smee.io) ---
WEBHOOK_PROXY_URL=[https://smee.io/SXA0wgagJl6hvkFk](https://smee.io/SXA0wgagJl6hvkFk)
```

*(Note: `install.ps1` also automatically parses optional Telegram Bot tokens, `chatId`, and backup Vault JSON blocks if included in `.env`.)*

---

## 🚀 Step-by-Step Installation

### Option A: Windows Host (PowerShell + Docker Desktop) — Recommended
Ensure **Docker Desktop** and its built-in **Kubernetes** cluster are running, then open **PowerShell as Administrator**:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. Full Idempotent Setup (CI/CD, GitOps, Metrics-Server, Vault, SonarQube & Observability Stack)
.\scripts\powershell\install.ps1

# 2. Optional Flags:
.\scripts\powershell\install.ps1 -CleanVault      # Force reset & re-initialize HashiCorp Vault
.\scripts\powershell\install.ps1 -SkipMonitoring  # Deploy CI/CD & GitOps stack only
```

#### Installation Phases (`install.ps1`):
- **Phase 0:** Loads `.env`, validates `docker`, `kubectl`, `helm`, and verifies the 3-Tier Binary Cache (`bin/`).
- **Phase 1:** Fixes volume permissions (`npm_jenkins_home`, `nexus_data`) and starts Docker Compose services (`config/docker-compose.yml`).
- **Phase 2:** Waits for Nexus 3 REST API, configures admin credentials, creates `raw-binaries`, and uploads cached binaries.
- **Phase 3:** Validates Kubernetes context (`docker-desktop`), installs `ingress-nginx`, configures the **Docker Compose Ingress Bridge**, and installs/patches **`metrics-server`** (`--kubelet-insecure-tls`) for HPA and `kubectl top`.
- **Phase 4:** Deploys lightweight ArgoCD, sets admin password from `.env`, and exposes `http://argocd.local`.
- **Phase 5:** Deploys `pgadmin4` into the `monitoring` namespace and exposes `http://pgadmin.local`.
- **Phase 6:** Deploys HashiCorp Vault, initializes/unseals via `vault-keys.json`, enables KV v2 (`secret/`), syncs all credentials, and exposes `http://vault.local`.
- **Phase 7:** Configures SonarQube password, creates `node-app-backend`, generates `jenkins-token-fixed`, updates `.env`, and syncs to Vault.
- **Phase 8:** Generates manifests in `k8s/monitoring/`, deploys MinIO + bucket job, `kube-prom` (with cross-namespace `ServiceMonitor` discovery), `thanos`, and `monitoring-ingress`.
- **Phase 9:** Automatically registers all `.local` domains (including `node-app-*.local`) into `C:\Windows\System32\drivers\etc\hosts` and flushes DNS.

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
| **Node.js App (Dev)**  | `http://node-app-dev.local`     | —                       | Web Chat UI (`/`), LLM API (`POST /ask`), `/metrics`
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

---

## 🔧 Troubleshooting & Operations Guide

### 1. Optimizing VmmemWSL Memory & Disk Usage
Running JVM workloads (Jenkins, SonarQube, Nexus) alongside Kubernetes, Prometheus, Thanos, and an embedded local LLM (`Qwen2.5-0.5B`) can cause WSL2 memory pressure or Kubernetes API (`127.0.0.1:6443`) TLS handshake timeouts. Create or update `C:\Users\<USER>\.wslconfig` to cap resource consumption:

```toml
[wsl2]
# The sweet spot for a total of 16GB of RAM (50% for WSL2, and the remaining 50% for Windows 11 + browser + Docker Desktop)
memory=8GB
processors=6
# Safe buffer when loading GGUF models into 6GB VRAM, or for Jenkins/SonarQube burst builds
swap=4GB
pageReporting=true
# More stable for CUDA/GPU memory allocation compared to 'gradual'
autoMemoryReclaim=disabled
```

*(Apply changes by running `wsl --shutdown` in PowerShell and restarting Docker Desktop.)*

---

### 2. Local DNS Resolution & Windows `hosts` Configuration
If local `.local` domains (`node-app-dev.local`, `node-app-staging.local`, `node-app-prod.local`, `argocd.local`, `grafana.local`) fail to resolve or `ipconfig /flushdns` returns `The requested operation requires elevation`, update the Windows `hosts` file using an elevated shell:

1. **Open PowerShell as Administrator** (`Win + X` → **Terminal (Admin)**).
2. **Append all environment domains and flush the DNS cache:**
   ```powershell
   Add-Content -Path "C:\Windows\System32\drivers\etc\hosts" -Value "`n127.0.0.1 node-app-dev.local node-app-staging.local node-app-prod.local"
   ipconfig /flushdns
   ```

---

### 3. Registering & Managing Multi-Environment Argo CD Applications (`k8s/argocd/application.yaml`)
Do **not** apply Helm values files directly via `kubectl apply -f k8s/helm-chart/values-dev.yaml` or deploy manually via `helm upgrade --install` if you want Argo CD to manage and track the workload.

* **Register All Environments (`dev`, `staging`, `prod`):**
  ```powershell
  kubectl apply -f k8s/argocd/application.yaml
  ```
* **Branch-to-Environment Mapping:**
  * `node-app-dev` → branch `dev` (`values-dev.yaml` → namespace `dev-apps`)
  * `node-app-staging` → branch `staging` (`values-staging.yaml` → namespace `staging-apps`)
  * `node-app-prod` → branch `main` (`values-prod.yaml` → namespace `prod-apps`)
* **HPA Coexistence (`ignoreDifferences`):** Each `Application` in `k8s/argocd/application.yaml` includes `ignoreDifferences` on `/spec/replicas` together with `RespectIgnoreDifferences=true` so Argo CD does not revert replica counts when HPA scales pods up or down.

---

### 4. Horizontal Pod Autoscaler (HPA) & `metrics-server` Troubleshooting
If Argo CD stays in **`Progressing`** or `kubectl get hpa -n dev-apps` displays `cpu: <unknown>/70%, memory: <unknown>/80%`:

1. **Verify `metrics-server` Pod & Metrics API:**
   ```powershell
   kubectl get pods -n kube-system -l k8s-app=metrics-server
   kubectl top pods -n dev-apps
   kubectl get hpa -n dev-apps
   ```
2. **Apply `--kubelet-insecure-tls` Patch Manually (if not run via `install.ps1`):**
   ```powershell
   kubectl apply -f [https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml](https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml)
   kubectl --% patch deployment metrics-server -n kube-system --type=json -p="[{\"op\": \"add\", \"path\": \"/spec/template/spec/containers/0/args/-\", \"value\": \"--kubelet-insecure-tls\"}]"
   ```
3. **Ensure `resources.requests` Are Defined:** HPA requires `resources.requests.cpu` and `resources.requests.memory` in `k8s/helm-chart/templates/deployment.yaml` (configured via `values-*.yaml`) to compute utilization percentages.

---

### 5. Application Observability (`ServiceMonitor` → Prometheus → Thanos → Grafana)
The Node.js application exposes Prometheus metrics on `GET /metrics` via `prom-client`, scraped automatically by `k8s/helm-chart/templates/servicemonitor.yaml` (matched by `release: kube-prom` and named port `http` on `service.yaml`).

* **Verify Scrape Target & Endpoint:**
  ```powershell
  kubectl get servicemonitor,svc,pods -n dev-apps
  curl.exe -s [http://node-app-dev.local/metrics](http://node-app-dev.local/metrics) | Select-Object -First 25
  ```
* **Useful PromQL Queries in Thanos (`http://thanos.local`) & Grafana (`http://grafana.local` → Explore → Thanos):**
  * **HTTP Request Rate (RPS):**
    ```promql
    sum by (route, status_code) (rate(node_app_http_requests_total{namespace="dev-apps"}[1m]))
    ```
  * **Average Local LLM Inference Latency (Seconds):**
    ```promql
    rate(node_app_ai_inference_duration_seconds_sum{namespace="dev-apps"}[5m]) / rate(node_app_ai_inference_duration_seconds_count{namespace="dev-apps"}[5m])
    ```
  * **Pod Resident Memory Usage (MB):**
    ```promql
    process_resident_memory_bytes{namespace="dev-apps"} / 1024 / 1024
    ```

---

### 6. Embedded Local LLM (`node-llama-cpp` + `Qwen2.5-0.5B`) Runtime Notes
- **Base Image Requirement:** `node-llama-cpp` requires `glibc` native C++ bindings; always use `node:22-bookworm-slim` (not `alpine`) and `"type": "module"` in `src/package.json`.
- **Pod Memory Sizing:** `Qwen2.5-0.5B-Instruct (Q4_K_M)` (~400 MB GGUF) requires at least `768Mi` memory request and `1536Mi` memory limit in `values-*.yaml` to prevent `OOMKilled` during model initialization.
- **Test Chat API via PowerShell:**
  ```powershell
  Invoke-RestMethod -Uri "[http://node-app-dev.local/ask](http://node-app-dev.local/ask)" `
    -Method Post `
    -ContentType "application/json" `
    -Body '{"prompt": "Apa fungsi ArgoCD di Kubernetes? Jawab singkat."}' | Format-List
  ```

---

### 7. Resolving Argo CD `ComparisonError`, `404 Not Found` Ingress & `ImagePullBackOff`
- **`ComparisonError` (Missing Branch):** Create and push `staging` and `main` from `dev`:
  ```powershell
  git checkout dev && git pull origin dev
  git checkout -B staging && git push -u origin staging
  git checkout -B main && git push -u origin main
  git checkout dev
  ```
- **Force Immediate Argo CD Hard Refresh:**
  ```powershell
  kubectl patch application node-app-dev -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  kubectl patch application node-app-staging -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  kubectl patch application node-app-prod -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
  ```

---

### 8. CI/CD Strategy: Image Promotion & Multi-Environment
To maintain production stability, the Jenkins pipeline follows the **Build Once, Deploy Anywhere** pattern:

* **Dev Environment (`branch: dev` — `http://node-app-dev.local`):** Checks out source code, runs unit tests, executes SonarQube SAST scan, builds the Docker image (e.g., `64-dev`), pushes to Docker Hub, and updates `values-dev.yaml`.
* **Staging Environment (`branch: staging` — `http://node-app-staging.local`):** **No rebuilds allowed.** Accepts `IMAGE_TAG_TO_PROMOTE`, re-tags the verified image (e.g., `58-staging`), and updates `values-staging.yaml`.
* **Production Environment (`branch: main` — `http://node-app-prod.local`):** **No rebuilds allowed.** Re-tags the verified image (e.g., `59-prod`) and updates `values-prod.yaml`, gated by a manual **Approval Gate**.

---

### 9. Resetting Jenkins Build Counter & Docker Maintenance
To clear build history and reset build numbering back to `#1` (`01-dev`), open **Jenkins → Manage Jenkins → Script Console** and run:

```groovy
def job = Jenkins.instance.getItem("npm-cicd")
job.builds.each { it.delete() }
job.nextBuildNumber = 1
job.saveNextBuildNumber()
println "Build history cleared. Next build will start at #1"
```

```powershell
# Reset WSL2 networking if Docker Desktop encounters SSL/API timeouts
wsl --shutdown

# Clean unused dangling images/containers (omit --volumes to keep persistent data)
docker system prune -a
```

---

### 10. Manual Build, Deploy & Verification (dev Environment)
When testing code changes (such as src/index.js or src/public/) locally without triggering the Jenkins CI/CD pipeline:

1. **Build & Push Docker Image:**

```powershell
   docker build -t ku12nia/nodejs:manual-test ./src
   docker push ku12nia/nodejs:manual-test
```
2. **Update Image Tag in Helm Values:**
Open k8s/helm-chart/values-dev.yaml and update the image tag to match manual-test (commit and push if Argo CD auto-sync is enabled):

```powershell
image:
  tag: "manual-test"
```

3. **Apply Argo CD Application & Restart Deployment:**

```powershell
# Ensure the Argo CD Application manifest is registered/updated
kubectl apply -f k8s/argocd/application.yaml

# Restart the deployment so Kubernetes pulls and runs the updated image
kubectl rollout restart deployment/node-app -n dev-apps

# Force a hard refresh in Argo CD (so there’s no need to wait for polling)
kubectl --% patch application node-app-dev -n argocd --type merge -p "{\"metadata\":{\"annotations\":{\"argocd.argoproj.io/refresh\":\"hard\"}}}"
```
4. **Verify Argo CD Sync Status, HPA & Pod Health:**

```powershell
# 1. Inspect which specific resource is still Progressing in Argo CD
kubectl get application node-app-dev -n argocd -o jsonpath="{range .status.resources[*]}{.kind}{'\t'}{.name}{'\t'}{.health.status}{'\t'}{.health.message}{'\n'}{end}"

# 2. Check HPA metrics (TARGETS column) and running Pods in dev-apps
kubectl get hpa,pods -n dev-apps
```

---

## 🛠️ Git Version Control Guide

```bash
git config --global user.name "Dedi Mohammad Kurnia"
git config --global user.email "dedimk.devops@gmail.com"

git status
git add .
git commit -m "feat(k8s): add metrics-server patch, HPA, ServiceMonitor and local LLM support"
git push origin dev
```

---

## 👨‍💻 Connect & Contribute

[![LinkedIn Profile](https://img.shields.io/badge/LinkedIn-Dedi_Mohammad_Kurnia-0A66C2?style=for-the-badge&logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)