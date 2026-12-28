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
        │   • Chat/Agent: qwen3:8b (Q4_K_M)    │
        │   • Embedding : nomic-embed-text     │
        └──────────────────────────────────────┘
```

### AI / LLMOps Components Breakdown

| Layer | Component | Role in AI Engineering Stack |
| :--- | :--- | :--- |
| **Inference Engine** | **Ollama (`ollama-llm`)** | Runs `qwen3:8b` (`Q4_K_M`) for reasoning/tool-calling and `nomic-embed-text` for embeddings on the host GPU (isolated VRAM). |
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

This project applies **Separation of Concerns**, dividing workloads between local Docker Compose services and Kubernetes deployments while unifying access through a single Ingress controller:

### 1. Core Services (Docker Compose + Kubernetes Ingress Bridge)
- **Jenkins (`http://jenkins.local` / `http://localhost:8080`):** Orchestrates automated CI/CD pipelines (checkout, SonarQube SAST analysis, unit testing, Docker image build & promotion, and Helm values updates).
- **SonarQube (`http://sonarqube.local` / `http://localhost:9002`):** Enforces code quality and security gates (`node-app-backend`). Automatically configured during setup with custom credentials and a static token (`jenkins-token-fixed`) saved to `.env` and synced to Vault.
- **Sonatype Nexus 3 (`http://nexus.local` / `http://localhost:8082`):** Hosts the `raw-binaries` repository (`docker-24.0.9.tgz`, `buildx-v0.14.0.linux-amd64`, `kubectl`, `argocd-linux-amd64`, `sonar-scanner-cli-5.0.1.3006-linux.zip`, `terraform_1.9.0_linux_amd64.zip`) backed by a 3-Tier Binary Cache (`bin/` -> local Nexus -> Downloads/Internet). Can also cache GGUF model artifacts for offline builds.
- **PostgreSQL + `pgvector` (`localhost:5432`):** Relational database and vector store backend for application workloads and RAG runbook embeddings.
- **Ollama (`ollama-llm` on Host GPU):** Serves local LLMs (`qwen3:8b` / `nomic-embed-text`) via `http://host.docker.internal:11434`.

### 2. Kubernetes Services (`docker-desktop`)
- **Ingress-Nginx Controller (`ingress-nginx` namespace):** Routes all local hostnames (`jenkins.local`, `nexus.local`, `sonarqube.local`, `argocd.local`, `pgadmin.local`, `vault.local`, `thanos.local`, `grafana.local`, `minio.local`, and `node-app-*.local`) to both Kubernetes services and Docker Compose host ports via `host.docker.internal` endpoints.
- **Metrics-Server (`kube-system` namespace):** Installed and patched with `--kubelet-insecure-tls` during setup to provide pod/node CPU and memory metrics for `kubectl top` and Kubernetes **HorizontalPodAutoscaler (`autoscaling/v2`)**.
- **ArgoCD (`argocd` namespace — `http://argocd.local`):** Lightweight GitOps continuous delivery controller managing `k8s/argocd/` and synchronizing workloads into `dev-apps`, `staging-apps`, and `prod-apps` with `ignoreDifferences` (`/spec/replicas`) enabled so ArgoCD coexists cleanly with HPA scaling.
- **HashiCorp Vault (`vault` namespace — `http://vault.local` / `http://localhost:8200`):** Deployed with persistent storage (`1Gi`), automatically initialized/unsealed via `vault-keys.json` (with `.env` JSON backup recovery), and pre-seeded with all service credentials under KV v2 (`secret/`).
- **pgAdmin 4 (`monitoring` namespace — `http://pgadmin.local` / `http://localhost:8081`):** Web GUI for managing PostgreSQL and `pgvector` tables.
- **Observability Stack (`monitoring` namespace):**
  - **MinIO (`http://minio.local`):** S3-compatible object storage (`thanos` bucket) initialized via `minio-create-bucket` Job.
  - **Kube-Prometheus Stack (`kube-prom`):** Prometheus with Thanos sidecar integration, cross-namespace `ServiceMonitor` discovery (`release: kube-prom`), and **Grafana (`http://grafana.local`)**.
  - **Thanos (`thanos`):** Deployed with Query (`http://thanos.local`), StoreGateway, and Compactor components backed by MinIO object storage.
- **Sample Node.js + Local LLM Application (`dev-apps`, `staging-apps`, `prod-apps`):**
  - Runs the web chat UI (`GET /`), inference/agent endpoint (`POST /ask`), and exposes `/metrics` (`prom-client`) for Prometheus/Thanos scraping (`node_app_http_requests_total`, `node_app_ai_inference_duration_seconds`). Supports both embedded fallback (`node-llama-cpp` + `Qwen2.5-0.5B-Instruct`) and host-accelerated Ollama (`qwen3:8b`).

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

# --- Local LLM (Ollama Host Integration) ---
OLLAMA_BASE_URL=http://host.docker.internal:11434
OLLAMA_CHAT_MODEL=qwen3:8b
OLLAMA_EMBED_MODEL=nomic-embed-text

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
WEBHOOK_PROXY_URL=https://smee.io/SXA0wgagJl6hvkFk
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

### 1. Optimizing VmmemWSL & GPU VRAM (`RTX 4050 6GB`)
Running JVM workloads (Jenkins, SonarQube, Nexus) alongside Kubernetes, Prometheus, Thanos, and a local LLM can cause WSL2 memory pressure or Kubernetes API (`127.0.0.1:6443`) TLS handshake timeouts. Create or update `C:\Users\<USER>\.wslconfig`:

```toml
[wsl2]
# Sweet spot for 16GB total RAM (50% WSL2, 50% Windows 11 + browser + Docker Desktop)
memory=8GB
processors=6
swap=4GB
pageReporting=true
# More stable for CUDA/GPU memory allocation compared to 'gradual'
autoMemoryReclaim=disabled
```

For **Ollama (`qwen3:8b`)** on a 6GB VRAM GPU, keep inference stable by setting:
- `OLLAMA_NUM_PARALLEL=1`
- `num_ctx=4096`

*(Apply WSL changes by running `wsl --shutdown` in PowerShell and restarting Docker Desktop.)*

---

### 2. Local DNS Resolution & Windows `hosts` Configuration
If local `.local` domains fail to resolve or `ipconfig /flushdns` requires elevation:

1. **Open PowerShell as Administrator** (`Win + X` $\rightarrow$ **Terminal (Admin)**).
2. **Append all environment domains and flush DNS:**
   ```powershell
   Add-Content -Path "C:\Windows\System32\drivers\etc\hosts" -Value "`n127.0.0.1 node-app-dev.local node-app-staging.local node-app-prod.local"
   ipconfig /flushdns
   ```

---

### 3. Registering & Managing Multi-Environment Argo CD Applications (`k8s/argocd/application.yaml`)
Do **not** apply Helm values files directly via `kubectl apply -f k8s/helm-chart/values-dev.yaml` if you want Argo CD to manage and track the workload.

* **Register All Environments (`dev`, `staging`, `prod`):**
  ```powershell
  kubectl apply -f k8s/argocd/application.yaml
  ```
* **Branch-to-Environment Mapping:**
  * `node-app-dev` $\rightarrow$ branch `dev` (`values-dev.yaml` $\rightarrow$ namespace `dev-apps`)
  * `node-app-staging` $\rightarrow$ branch `staging` (`values-staging.yaml` $\rightarrow$ namespace `staging-apps`)
  * `node-app-prod` $\rightarrow$ branch `main` (`values-prod.yaml` $\rightarrow$ namespace `prod-apps`)
* **HPA Coexistence (`ignoreDifferences`):** Each `Application` in `k8s/argocd/application.yaml` includes `ignoreDifferences` on `/spec/replicas` together with `RespectIgnoreDifferences=true` so Argo CD does not revert replica counts when HPA scales pods.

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
   kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
   kubectl --% patch deployment metrics-server -n kube-system --type=json -p="[{\"op\": \"add\", \"path\": \"/spec/template/spec/containers/0/args/-\", \"value\": \"--kubelet-insecure-tls\"}]"
   ```
3. **Ensure `resources.requests` Are Defined:** HPA requires `resources.requests.cpu` and `resources.requests.memory` in `k8s/helm-chart/templates/deployment.yaml` (`values-*.yaml`).

---

### 5. Application Observability (`ServiceMonitor` $\rightarrow$ Prometheus $\rightarrow$ Thanos $\rightarrow$ Grafana)
The Node.js application exposes Prometheus metrics on `GET /metrics` via `prom-client`, scraped automatically by `k8s/helm-chart/templates/servicemonitor.yaml` (matched by `release: kube-prom` and named port `http`).

* **Verify Scrape Target & Endpoint:**
  ```powershell
  kubectl get servicemonitor,svc,pods -n dev-apps
  curl.exe -s http://node-app-dev.local/metrics | Select-Object -First 25
  ```
* **Useful PromQL Queries in Thanos (`http://thanos.local`) & Grafana (`http://grafana.local`):**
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

### 6. Local LLM Runtime Notes (`Ollama` & `node-llama-cpp` Fallback)
- **Primary Mode (Ollama GPU):** Connects from Kubernetes pods to `http://host.docker.internal:11434` using `qwen3:8b` (`Q4_K_M`) and `nomic-embed-text`.
- **Embedded Fallback (`node-llama-cpp` + `Qwen2.5-0.5B`):** Requires `node:22-bookworm-slim` (`glibc`, not `alpine`), `"type": "module"` in `src/package.json`, and at least `768Mi` request / `1536Mi` limit.
- **Test Chat / Agent API via PowerShell:**
  ```powershell
  Invoke-RestMethod -Uri "http://node-app-dev.local/ask" `
    -Method Post `
    -ContentType "application/json" `
    -Body '{"prompt": "Kenapa node-app-hpa di dev-apps statusnya Degraded?"}' | Format-List
  ```

---

### 7. Resolving Argo CD `ComparisonError`, `404 Not Found` Ingress & `ImagePullBackOff`
- **`ComparisonError` (Missing Branch):**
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
Following the **Build Once, Deploy Anywhere** pattern:
* **Dev (`branch: dev` — `http://node-app-dev.local`):** Checkout, unit tests, SonarQube SAST, Docker build (e.g., `64-dev`), push to Docker Hub, update `values-dev.yaml`.
* **Staging (`branch: staging` — `http://node-app-staging.local`):** **No rebuild.** Re-tags verified image via `IMAGE_TAG_TO_PROMOTE` and updates `values-staging.yaml`.
* **Production (`branch: main` — `http://node-app-prod.local`):** **No rebuild.** Re-tags verified image and updates `values-prod.yaml`, gated by a manual **Approval Gate**.

---

### 9. Resetting Jenkins Build Counter & Docker Maintenance
Open **Jenkins $\rightarrow$ Manage Jenkins $\rightarrow$ Script Console**:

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

### 10. Manual Build, Deploy & Verification (`dev` Environment)

```powershell
# 1. Build & Push Docker Image
docker build -t ku12nia/nodejs:manual-test ./src
docker push ku12nia/nodejs:manual-test

# 2. Update tag in k8s/helm-chart/values-dev.yaml -> tag: "manual-test"

# 3. Apply Argo CD Application & Restart Deployment
kubectl apply -f k8s/argocd/application.yaml
kubectl rollout restart deployment/node-app -n dev-apps
kubectl patch application node-app-dev -n argocd --type merge -p "{\"metadata\":{\"annotations\":{\"argocd.argoproj.io/refresh\":\"hard\"}}}"

# 4. Verify Argo CD Sync Status, HPA & Pod Health
kubectl get application node-app-dev -n argocd -o jsonpath="{range .status.resources[*]}{.kind}{'\t'}{.name}{'\t'}{.health.status}{'\t'}{.health.message}{'\n'}{end}"
kubectl get hpa,pods -n dev-apps

# 5. Catetan
kubectl scale deploy node-app -n staging-apps --replicas=0
kubectl scale deploy node-app -n prod-apps --replicas=0

kubectl scale deploy kube-prom-grafana -n monitoring --replicas=0
kubectl scale deploy kube-prom-kube-prometheus-operator -n monitoring --replicas=0
kubectl scale deploy kube-prom-kube-state-metrics -n monitoring --replicas=0
kubectl scale deploy minio -n monitoring --replicas=0
kubectl scale deploy thanos-compactor -n monitoring --replicas=0
kubectl scale deploy thanos-query -n monitoring --replicas=0

kubectl scale statefulset prometheus-kube-prom-kube-prometheus-prometheus -n monitoring --replicas=0
kubectl scale statefulset thanos-storegateway -n monitoring --replicas=0

docker build -t ku12nia/nodejs:sre-copilot ./src

docker rm -f ollama-llm
docker run -d `
  --gpus "device=0" `
  --restart unless-stopped `
  --name ollama-llm `
  -p 11434:11434 `
  -v ollama_models:/root/.ollama `
  -e NVIDIA_VISIBLE_DEVICES=all `
  -e NVIDIA_DRIVER_CAPABILITIES=compute,utility `
  -e OLLAMA_FLASH_ATTENTION=1 `
  -e OLLAMA_KV_CACHE_TYPE=q8_0 `
  -e OLLAMA_MAX_LOADED_MODELS=1 `
  -e OLLAMA_NUM_PARALLEL=1 `
  ollama/ollama:latest

--hit--

1..10 | ForEach-Object {
    curl.exe -s http://node-app-dev.local/ > $null
    Start-Sleep -Seconds 1
}

k8s/
├── argocd/
│   ├── application.yaml        # (yang sudah ada)
│   └── argocd-values.yaml      # statis 100%, tidak perlu placeholder
├── ingress/
│   └── nginx-ingress.yaml      # semua Ingress + bridge Docker Compose
├── minio/
│   └── minio-stack.yaml        # template Deployment, Service, Job MinIO
└── monitoring/
    ├── prom-values.yaml        # template Helm values Prometheus
    ├── thanos-objstore-secret.yaml
    └── thanos-values.yaml      # template Helm values Thanos


### 3. Checklist file yang aman dihapus setelah digabung
Setelah semua Ingress dipindah ke `k8s/ingress/nginx-ingress.yaml` (atau di-handle `install.ps1`), kamu bisa menghapus file-file yang berserakan ini[cite: 4]:
* `k8s/monitoring/minio-ingress.yaml`[cite: 4]
* `k8s/monitoring/minio-stack.yaml`[cite: 4]
* `k8s/argocd/argocd-ingress.yaml`[cite: 4]
* `k8s/minio/minio-ingress.yaml`[cite: 4]
* `k8s/monitoring/monitoring-ingress.yaml`[cite: 4]
* `k8s/pgadmin-ingress.yaml`[cite: 4]
* `k8s/vault-ingress.yaml`[cite: 4]

**Jangan lupa:** di `install.ps1`, ubah path yang tadinya mengarah ke `k8s\compose-ingress\docker-compose-ingress.yaml` menjadi `k8s\ingress\nginx-ingress.yaml` supaya tidak error file not found[cite: 3].

*Verifikasi:* Setelah merapikan file, jalankan `kubectl apply -f k8s/ingress/nginx-ingress.yaml` lalu `kubectl get ingress -A`. Semua domain (`argocd.local`, `minio.local`, `pgadmin.local`, dll.) harus tetap muncul dengan kolom `ADDRESS` terisi.


# Stop Jenkins, SonarQube, Nexus saja (PostgreSQL & Ollama tetap nyala)
docker compose -f config\docker-compose.yml --env-file .env -p npm-cicd-local stop jenkins sonarqube nexus


docker exec ollama-llm ollama pull qwen3:4b

Invoke-RestMethod -Uri "http://node-app-dev.local/ask" -Method Post -ContentType "application/json" `
  -Body '{"prompt":"Cek status pods di namespace dev-apps","bypass_cache":true}' | Format-List

Invoke-RestMethod -Uri "http://node-app-dev.local/ask" -Method Post -ContentType "application/json" `
  -Body '{"prompt":"/rca kenapa node-app-hpa degraded di dev-apps?","mode":"deep","bypass_cache":true}' | Format-List

```

---

## 🛠️ Git Version Control Guide

```bash
git config --global user.name "Dedi Mohammad Kurnia"
git config --global user.email "dedimk.devops@gmail.com"

git status
git add .
git commit -m "feat(ai): document Autonomous SRE Co-Pilot architecture (RAG, MCP, Ollama)"
git push origin dev
```

---

## 👨‍💻 Connect & Contribute

[![LinkedIn Profile](https://img.shields.io/badge/LinkedIn-Dedi_Mohammad_Kurnia-0A66C2?style=for-the-badge&logo=linkedin)](https://www.linkedin.com/in/dedimohammadkurnia/)