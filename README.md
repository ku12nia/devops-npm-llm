![Jenkins](https://img.shields.io/badge/Jenkins-CI-blue?logo=jenkins)
![ArgoCD](https://img.shields.io/badge/ArgoCD-CD-orange?logo=argo)
![Kubernetes](https://img.shields.io/badge/Kubernetes-GitOps-blue?logo=kubernetes)
![Docker](https://img.shields.io/badge/Docker-Desktop-2496ED?logo=docker)
![Node.js](https://img.shields.io/badge/Node.js-v22_AI_Orchestrator-339933?logo=nodedotjs)
![Ollama](https://img.shields.io/badge/Ollama-Qwen3_8B_Local_LLM-000000?logo=ollama)
![RAG](https://img.shields.io/badge/RAG-pgvector-336791?logo=postgresql)
![MCP](https://img.shields.io/badge/MCP-SRE_Agent_Tools-6E56CF)
![Redis](https://img.shields.io/badge/Redis-Semantic_Cache-DC382D?logo=redis)
![Langfuse](https://img.shields.io/badge/Langfuse-LLMOps_Tracing-000000)
![Terraform](https://img.shields.io/badge/Terraform-Infrastructure-7B42BC?logo=terraform)
![Nexus](https://img.shields.io/badge/Nexus-Repository-1B1C1D?logo=sonatype)
![SonarQube](https://img.shields.io/badge/SonarQube-Security-4E9BCD?logo=sonarqube)
![Vault](https://img.shields.io/badge/Vault-Secrets-FF0000?logo=vault)
![Prometheus](https://img.shields.io/badge/Prometheus-Monitoring-E6522C?logo=prometheus)
![Thanos](https://img.shields.io/badge/Thanos-HA_Metrics-7B42BC?logo=prometheus)
![Grafana](https://img.shields.io/badge/Grafana-Dashboard-F46800?logo=grafana)
![MinIO](https://img.shields.io/badge/MinIO-Object_Storage-C72E49?logo=minio)
[![LinkedIn](https://img.shields.io/badge/Connect-LinkedIn-0A66C2?logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)

This repository provides a ready-to-use **Full-Stack Local DevOps, GitOps, LLMOps & Autonomous SRE AI** ecosystem. It bridges production-grade platform engineering—**Jenkins**, **SonarQube**, **PostgreSQL + pgAdmin 4**, **HashiCorp Vault**, **Sonatype Nexus 3**, **Prometheus + Thanos + MinIO + Grafana**, **Kubernetes HPA (`metrics-server`)**, and **ArgoCD**—with a modern **Applied AI / Agentic SRE Co-Pilot** architecture powered by **RAG (`pgvector`)**, **Model Context Protocol (MCP)**, **Redis semantic caching**, **Langfuse observability**, and a **local GPU-accelerated LLM (Ollama)**.

---

## 🤖 Autonomous SRE Co-Pilot Architecture (RAG + MCP + Local LLM)

Beyond standard CI/CD and GitOps, the workload (`src/`) is designed as an **Autonomous SRE Co-Pilot** capable of answering runbook questions (**RAG**) and safely inspecting live Kubernetes resources (**MCP**) to perform automated Root Cause Analysis (RCA).

```text
[ User / SRE (Web UI / CLI / Slack) ]
                 │
                 ▼
┌──────────────────────────────────────────────────────────┐
│            Kubernetes Cluster (ns: dev-apps)             │
│                                                          │
│  ┌────────────────────────────────────────────────────┐  │
│  │  SRE Agent Backend (Node.js v22 / Express)         │  │
│  │  • Orchestrator (Tool Calling + RAG Pipeline)      │  │
│  │  • Semantic Cache (Redis)                          │  │
│  │  • Observability Hook (OpenTelemetry -> Langfuse)  │  │
│  └───────────┬───────────────────────┬────────────────┘  │
│              │                       │                   │
│     (1) RAG Retrieval       (2) Tool Execution (MCP)     │
│              ▼                       ▼                   │
│  ┌──────────────────────┐ ┌───────────────────────────┐  │
│  │ PostgreSQL + pgvector│ │ SRE MCP Server (Stdio/SSE)│  │
│  │ • Runbooks & SOPs    │ │ • k8s_get_failing_pods    │  │
│  │ • README & Postmortem│ │ • k8s_get_pod_logs        │  │
│  │ • Helm/Manifest Docs │ │ • describe_hpa            │  │
│  └──────────────────────┘ └─────────────┬─────────────┘  │
│                                         │                │
│                                         ▼                │
│                              [ Kubernetes API / ArgoCD ] │
└──────────────────────────┬───────────────────────────────┘
                           │ (3) LLM Inference (HTTP)
                           ▼
        ┌──────────────────────────────────────┐
        │   Host Windows (RTX 4050 6GB VRAM)   │
        │   Ollama Container (ollama-llm)      │
        │   • Auto Profile: gpu-low-vram       │
        │   • Chat/Agent: qwen3:8b (Q4_K_M)    │
        │   • Embedding : nomic-embed-text     │
        └──────────────────────────────────────┘
```

### AI / LLMOps Components Breakdown

| Layer | Component | Role in AI Engineering Stack |
| :--- | :--- | :--- |
| **Inference Engine** | **Ollama (`ollama-llm`)** | Runs `qwen3:8b` (`Q4_K_M`) for reasoning/tool-calling and `nomic-embed-text` for embeddings on the host GPU (auto-configured `gpu-low-vram` mode with `OLLAMA_FLASH_ATTENTION=1` & `OLLAMA_KV_CACHE_TYPE=q8_0`). |
| **Orchestrator** | **Node.js v22 (`dev-apps`)** | Handles request flow: Redis cache check $\rightarrow$ `pgvector` RAG lookup $\rightarrow$ Ollama tool-calling $\rightarrow$ MCP execution $\rightarrow$ structured RCA response. |
| **Knowledge Base (RAG)** | **PostgreSQL + `pgvector`** | Stores chunked Markdown runbooks, READMEs, and troubleshooting SOPs with metadata filtering (`service_name`, `category`, `severity`). |
| **Action Layer (MCP)** | **`sre-mcp-server`** | Exposes **read-only** Kubernetes tools (`get_failing_pods`, `get_pod_logs`, `describe_hpa`) via RBAC ServiceAccount for safe AI guardrails. |
| **Caching & Resilience** | **Redis** | Semantic/exact-match caching for repeated SRE queries, reducing GPU load and cutting response latency. |
| **LLMOps Observability** | **Langfuse** (self-hosted) | Tracks Time To First Token (TTFT), token usage, prompt/RAG traces, and MCP tool execution latency. |

> **Demo Scenario (RCA Automation):**  
> *User:* *"Kenapa `node-app-hpa` di namespace `dev-apps` statusnya Degraded?"*  
> 1. Orchestrator retrieves HPA troubleshooting runbooks from **`pgvector`**.  
> 2. `qwen3:8b` calls MCP tool **`describe_hpa("dev-apps", "node-app-hpa")`**.  
> 3. Combining live cluster state + runbook context, the Co-Pilot returns the exact root cause and a ready-to-commit YAML patch for ArgoCD.

---

## 🏗️ Infrastructure & Ecosystem

This project applies **Separation of Concerns**, dividing workloads between local Docker Compose services and Kubernetes deployments while unifying access through a **single centralized Ingress manifest (`k8s/ingress/nginx-ingress.yaml`)**:

### 1. Core Services (Docker Compose + Centralized Ingress Bridge)
- **Jenkins (`http://jenkins.local` / `http://localhost:8080`):** Orchestrates automated CI/CD pipelines (checkout, SonarQube SAST analysis, unit testing, Docker image build & promotion, and Helm values updates).
- **SonarQube (`http://sonarqube.local` / `http://localhost:9002`):** Enforces code quality and security gates (`node-app-backend`). Automatically configured during setup with custom credentials and a static token (`jenkins-token-fixed`) saved to `.env` and synced to Vault.
- **Sonatype Nexus 3 (`http://nexus.local` / `http://localhost:8082`):** Hosts the `raw-binaries` repository (`docker-24.0.9.tgz`, `buildx-v0.14.0.linux-amd64`, `kubectl`, `argocd-linux-amd64`, `sonar-scanner-cli-5.0.1.3006-linux.zip`, `terraform_1.9.0_linux_amd64.zip`) backed by a 3-Tier Binary Cache (`bin/` $\rightarrow$ local Nexus $\rightarrow$ Downloads/Internet).
- **PostgreSQL + `pgvector` (`localhost:5432`):** Relational database and vector store backend for application workloads and RAG runbook embeddings.
- **Ollama (`ollama-llm` on Host GPU):** Automatically detects local NVIDIA GPU via `nvidia-smi` (with fallback path `C:\Windows\System32\nvidia-smi.exe`) and selects `gpu-low-vram` ($\le 6500$ MB), `gpu-high-vram`, or `cpu`. Serves `qwen3:8b` and `nomic-embed-text` at `http://host.docker.internal:11434`.

### 2. Kubernetes Services (`docker-desktop`)
- **Centralized Ingress-Nginx (`k8s/ingress/nginx-ingress.yaml`):** Consolidates all Kubernetes Ingress rules and Docker Compose bridge endpoints (`jenkins.local`, `nexus.local`, `sonarqube.local`, `argocd.local`, `pgadmin.local`, `vault.local`, `thanos.local`, `grafana.local`, `minio.local`, and `node-app-*.local`) into one maintainable manifest.
- **Metrics-Server (`kube-system` namespace):** Installed and patched with `--kubelet-insecure-tls` during setup to provide pod/node CPU and memory metrics for `kubectl top` and Kubernetes **HorizontalPodAutoscaler (`autoscaling/v2`)**.
- **ArgoCD (`argocd` namespace — `http://argocd.local`):** Lightweight GitOps continuous delivery controller with `crds.install=true`, managing `k8s/argocd/application.yaml` into `dev-apps`, `staging-apps`, and `prod-apps` with `ignoreDifferences` (`/spec/replicas`) enabled for HPA coexistence.
- **HashiCorp Vault (`devops` namespace — `http://vault.local` / `http://localhost:8200`):** Deployed with persistent storage (`1Gi`), automatically initialized/unsealed via `vault-keys.json` (with `.env` JSON backup recovery), and pre-seeded with all service credentials under KV v2 (`secret/`).
- **pgAdmin 4 (`monitoring` namespace — `http://pgadmin.local` / `http://localhost:8081`):** Web GUI for managing PostgreSQL and `pgvector` tables.
- **Observability Stack (`monitoring` namespace — Optional via `-WithMonitoring`):**
  - **MinIO (`http://minio.local`):** S3-compatible object storage (`thanos` bucket) initialized via `minio-create-bucket` Job.
  - **Kube-Prometheus Stack (`kube-prom`):** Prometheus with Thanos sidecar integration, cross-namespace `ServiceMonitor` discovery (`release: kube-prom`), and **Grafana (`http://grafana.local`)**.
  - **Thanos (`thanos`):** Query (`http://thanos.local`), StoreGateway, and Compactor components backed by MinIO.
  - **Conditional `ServiceMonitor`:** `install.ps1` automatically patches ArgoCD `node-app-dev` (`monitoring.enabled=true` when `-WithMonitoring` is set, or `false` when skipped) so sync never fails on missing `monitoring.coreos.com/v1` CRDs.
- **Sample Node.js + Local LLM Application (`dev-apps`, `staging-apps`, `prod-apps`):** Runs the web chat UI (`GET /`), inference/agent endpoint (`POST /ask`), and exposes `/metrics` (`prom-client`) for Prometheus/Thanos scraping.

---

## 📂 Repository Structure

```text
📦 devops-npm-llm
 ┣ 📜 Jenkinsfile                     # Multi-environment CI/CD pipeline script
 ┣ 📂 bin                             # Cached Linux binaries uploaded to Nexus raw-binaries
 ┣ 📂 config                          # Local Docker Compose & Jenkins build definitions
 ┃ ┣ 📜 docker-compose.yml            # Jenkins, PostgreSQL, Nexus, SonarQube stack
 ┃ ┣ 📜 Dockerfile.win                # Jenkins Dockerfile for Windows Host workflow
 ┃ ┣ 📜 Dockerfile.linux              # Jenkins Dockerfile for Linux Host workflow
 ┃ ┗ 📜 prometheus.yml                # Prometheus configuration reference
 ┣ 📂 k8s
 ┃ ┣ 📂 argocd                        # ArgoCD Helm values & Application manifests
 ┃ ┃ ┣ 📜 argocd-values.yaml          # Static values (crds.install=true)
 ┃ ┃ ┗ 📜 application.yaml            # Multi-env Applications with HPA ignoreDifferences
 ┃ ┣ 📂 ingress                       # Centralized Ingress & Docker Compose bridge
 ┃ ┃ ┗ 📜 nginx-ingress.yaml          # Single manifest for all *.local domains
 ┃ ┣ 📂 minio                         # MinIO object storage manifest template
 ┃ ┃ ┗ 📜 minio-stack.yaml
 ┃ ┣ 📂 monitoring                    # Monitoring Helm values & Secret templates
 ┃ ┃ ┣ 📜 prom-values.yaml
 ┃ ┃ ┣ 📜 thanos-objstore-secret.yaml
 ┃ ┃ ┗ 📜 thanos-values.yaml
 ┃ ┗ 📂 helm-chart                    # Application Helm Chart (dev, staging, prod values)
 ┃   ┣ 📂 templates
 ┃   ┃ ┣ 📜 deployment.yaml           # Deployment with configurable compute resources
 ┃   ┃ ┣ 📜 service.yaml              # ClusterIP Service exposing named 'http' port
 ┃   ┃ ┣ 📜 ingress.yaml              # Ingress rules for *.local domains
 ┃   ┃ ┣ 📜 servicemonitor.yaml       # Conditional ServiceMonitor (monitoring.enabled)
 ┃   ┃ ┗ 📜 hpa.yaml                  # HorizontalPodAutoscaler (autoscaling/v2)
 ┃   ┣ 📜 Chart.yaml
 ┃   ┣ 📜 values-dev.yaml
 ┃   ┣ 📜 values-staging.yaml
 ┃   ┗ 📜 values-prod.yaml
 ┣ 📂 scripts
 ┃ ┣ 📂 bash                          # Linux / Vagrant setup & teardown scripts
 ┃ ┃ ┣ 📜 install.sh
 ┃ ┃ ┣ 📜 teardown.sh
 ┃ ┃ ┗ 📜 Vagrantfile
 ┃ ┗ 📂 powershell                    # Unified Windows PowerShell automation scripts
 ┃   ┣ 📜 install.ps1                 # Master installer (Phases 0–10)
 ┃   ┗ 📜 uninstall.ps1               # Master uninstaller, Hibernate & -ResetWsl
 ┣ 📂 src                             # Node.js v22 AI Orchestrator + prom-client app
 ┃ ┣ 📜 Dockerfile                    # node:22-bookworm-slim base image
 ┃ ┣ 📜 index.js                      # Express server, Web UI, /ask LLM & /metrics endpoints
 ┃ ┣ 📜 index.test.js                 # Jest unit tests
 ┃ ┗ 📜 package.json                  # ESM ("type": "module") dependencies
 ┣ 📜 .env                            # Environment variables, credentials & local hostnames
 ┗ 📜 vault-keys.json                 # Auto-generated Vault unseal key & root token
```

---

## ⚙️ Environment Variables (`.env` Setup)

Create a `.env` file in the project root before running `install.ps1`:

```env
# --- Jenkins Workspace & Credentials ---
LOCAL_PROJECT_PATH=C:/Users/evoel/Downloads/labs_dedi/devops-npm-llm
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

# --- Kubernetes & Namespaces ---
KUBE_CONTEXT=docker-desktop
NAMESPACE=monitoring
MINIO_NAMESPACE=devops

# --- Local LLM (Ollama Host Integration) ---
OLLAMA_BASE_URL=http://host.docker.internal:11434
OLLAMA_CHAT_MODEL=qwen3:8b
OLLAMA_EMBED_MODEL=nomic-embed-text

# --- MinIO Object Storage ---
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
WEBHOOK_PROXY_URL=https://smee.io/SXA0wgagJl6hvkFk
```

---

## 🚀 Step-by-Step Installation

### Option A: Windows Host (PowerShell + Docker Desktop) — Recommended
Ensure **Docker Desktop** and its built-in **Kubernetes** cluster are running, then open **PowerShell as Administrator**:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. Core Setup (CI/CD, GitOps, Ollama GPU, Vault, SonarQube, Centralized Ingress)
#    Automatically sets ArgoCD monitoring.enabled=false
.\scripts\powershell\install.ps1

# 2. Full Setup including Observability Stack (Prometheus + Thanos + Grafana)
#    Automatically sets ArgoCD monitoring.enabled=true
.\scripts\powershell\install.ps1 -WithMonitoring

# 3. Force reset & re-initialize HashiCorp Vault
.\scripts\powershell\install.ps1 -CleanVault
```

#### Installation Phases (`install.ps1`):
- **Phase 0:** Loads `.env`, validates `docker`, `kubectl`, `helm`, and verifies the 3-Tier Binary Cache (`bin/`).
- **Phase 1:** Starts Docker Compose services (`config/docker-compose.yml`).
- **Phase 2:** Detects host GPU (`nvidia-smi` with `System32` fallback), automatically configures `ollama-llm` (`gpu-low-vram` / `gpu-high-vram` / `cpu`), and pulls models if needed.
- **Phase 3:** Configures Nexus 3 REST API, `raw-binaries` repository, and uploads cached binaries.
- **Phase 4:** Validates Kubernetes context (`docker-desktop`), installs `ingress-nginx`, applies **`k8s/ingress/nginx-ingress.yaml`**, and installs/patches `metrics-server`.
- **Phase 5:** Deploys ArgoCD (`crds.install=true`), sets admin password, and bootstraps `k8s/argocd/application.yaml`.
- **Phase 6–9:** Deploys pgAdmin 4, MinIO, HashiCorp Vault (auto-init/unseal + KV v2 seeding), SonarQube config, and registers `.local` domains in Windows `hosts`.
- **Phase 10:** *(Optional via `-WithMonitoring`)* Deploys Kube-Prometheus Stack + Thanos, reapplies `nginx-ingress.yaml`, and toggles `monitoring.enabled` on ArgoCD `node-app-dev`.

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

| Service | Ingress URL | Fallback Direct URL | Configured Credentials (`.env`) |
| :--- | :--- | :--- | :--- |
| **Jenkins** | `http://jenkins.local` | `http://localhost:8080` | User: `JENKINS_USER` / Pass: `JENKINS_PASSWORD` |
| **Nexus 3** | `http://nexus.local` | `http://localhost:8082` | User: `admin` / Pass: `NEXUS_PASSWORD` |
| **SonarQube** | `http://sonarqube.local` | `http://localhost:9002` | User: `admin` / Pass: `SONAR_PASSWORD` |
| **ArgoCD UI** | `http://argocd.local` | — | User: `admin` / Pass: `ARGOCD_PASSWORD` |
| **pgAdmin 4** | `http://pgadmin.local` | `http://localhost:8081` | User: `PGADMIN_EMAIL` / Pass: `PGADMIN_PASSWORD` |
| **HashiCorp Vault** | `http://vault.local` | `http://localhost:8200` | Root Token in `vault-keys.json` & terminal |
| **Grafana UI** | `http://grafana.local` | — | User: `admin` / Pass: `GRAFANA_PASSWORD` |
| **Thanos Query UI** | `http://thanos.local` | — | DS: `http://thanos-query.monitoring.svc.cluster.local:9090` |
| **MinIO Console** | `http://minio.local` | — | User: `MINIO_ROOT_USER` / Pass: `MINIO_ROOT_PASSWORD` |
| **PostgreSQL** | — | `localhost:5432` | User: `postgres` / Pass: `POSTGRES_PASSWORD` |
| **Ollama (Host LLM)** | — | `http://localhost:11434` | `qwen3:8b` & `nomic-embed-text` |
| **Node.js App (Dev)** | `http://node-app-dev.local` | — | Web Chat UI (`/`), LLM API (`POST /ask`), `/metrics` |
| **Node.js App (Stg)** | `http://node-app-staging.local` | — | Public endpoint (Namespace: `staging-apps`) |
| **Node.js App (Prod)** | `http://node-app-prod.local` | — | Public endpoint (Namespace: `prod-apps`) |

> **💡 Tip (Connecting Kubernetes pgAdmin to Docker PostgreSQL):** Use `host.docker.internal` (or your host machine's local IPv4 address from `ipconfig`) as the Host name/address when adding the server in pgAdmin.

---

## 🔌 API Endpoints (`node-app` — Hybrid Local LLM)

The Autonomous SRE Co-Pilot (`src/index.js`) exposes the following endpoints at `http://node-app-dev.local`:

| Method | Endpoint | Description | Request / Response |
| :--- | :--- | :--- | :--- |
| **`GET`** | `/` | Serves the Web Chat UI (`src/public/index.html`) with mode selector (`Auto`, `Fast`, `Deep`) & cache bypass toggle. | Returns HTML page |
| **`POST`** | `/ask` | Sends an SRE prompt to the local Ollama hybrid router (`qwen3:4b` for `fast`, `qwen3:8b` for `deep`) with read-only K8s tool calling (`get_pods_status`, `get_pod_logs`, `describe_hpa`). | **Body:** `{ "prompt": "...", "mode": "fast" \| "deep", "bypass_cache": true \| false }`<br>**Response:** `{ mode, model, duration_seconds, cached, tools_used, prompt, answer }` |
| **`GET`** | `/metrics` | Exposes Prometheus metrics (`prom-client`) including HTTP counters, AI inference duration histogram (`mode`, `model` labels), and tool call counts. | Prometheus text format |

> **Internal Upstream:** Calls `POST http://host.docker.internal:11434/api/chat` on the host `ollama-llm` container (with `OLLAMA_MAX_LOADED_MODELS=1` for safe VRAM auto-swap on 6GB GPUs).

---

## 🛠️ Hibernate (Scale-Down / Scale-Up) & Full Cleanup

`uninstall.ps1` is wrapped in `try / catch / finally` for clean error reporting and supports zero-data-loss hibernation, full teardown, and optional WSL shutdown:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

# 1. Hibernate Lab (Scale all K8s pods to 0 & stop Compose containers; preserves all data/PVCs)
.\scripts\powershell\uninstall.ps1 -ScaleDown

# 2. Wake Up Lab (Scale K8s pods back up in dependency order & start Compose containers)
.\scripts\powershell\uninstall.ps1 -ScaleUp

# 3. Remove ArgoCD sample applications only
.\scripts\powershell\uninstall.ps1 -OnlyArgoSamples

# 4. Full Cleanup (Preserves Ollama models & Docker volumes)
.\scripts\powershell\uninstall.ps1

# 5. Full Cleanup + Shutdown WSL (resets kubelet/VmmemWSL state)
.\scripts\powershell\uninstall.ps1 -ResetWsl
```

---

## 🔧 Troubleshooting & Quick Reference

### 1. Optimizing VmmemWSL & GPU VRAM (`RTX 4050 6GB`)
Create or update `C:\Users\<USER>\.wslconfig`:

```toml
[wsl2]
memory=8GB
processors=6
swap=4GB
pageReporting=true
autoMemoryReclaim=disabled
```

Apply changes by running `wsl --shutdown` in PowerShell and restarting Docker Desktop.

### 2. Verify Centralized Ingress & Ollama GPU Mode
```powershell
# Verify all centralized Ingress routes
kubectl apply -f k8s/ingress/nginx-ingress.yaml
kubectl get ingress -A

# Verify GPU detection inside ollama-llm container
docker exec ollama-llm nvidia-smi --query-gpu=name,memory.total --format=csv,noheader
```

### 3. Force ArgoCD Hard Refresh & Toggle `ServiceMonitor`
```powershell
# Toggle ServiceMonitor manually (if needed)
kubectl patch application node-app-dev -n argocd --type merge -p '{"spec":{"source":{"helm":{"parameters":[{"name":"monitoring.enabled","value":"false"}]}}}}'

# Hard refresh all environments
kubectl patch application node-app-dev -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
kubectl patch application node-app-staging -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
kubectl patch application node-app-prod -n argocd --type merge -p '{"metadata":{"annotations":{"argocd.argoproj.io/refresh":"hard"}}}'
```

### 4. Test Chat / Agent API & Prometheus Metrics
```powershell
Invoke-RestMethod -Uri "http://node-app-dev.local/ask" `
  -Method Post `
  -ContentType "application/json" `
  -Body '{"prompt": "Kenapa node-app-hpa di dev-apps statusnya Degraded?"}' | Format-List

curl.exe -s http://node-app-dev.local/metrics | Select-Object -First 25
```

---

## 🛠️ Git Version Control Guide

```bash
git config --global user.name "Dedi Mohammad Kurnia"
git config --global user.email "dedimk.devops@gmail.com"

git status
git add .
git commit -m "docs: update README with centralized ingress, GPU auto-detect, and conditional ServiceMonitor"
git push origin dev
```

---

## 👨‍💻 Connect & Contribute

[![LinkedIn Profile](https://img.shields.io/badge/LinkedIn-Dedi_Mohammad_Kurnia-0A66C2?style=for-the-badge&logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)