# ==============================================================================
# Stack 1 (Continuous Integration): Jenkins, Nexus 3, MinIO (S3 Backend), SonarQube, Vault.
# Stack 2 (Observability) : Kube-Prometheus, Thanos, Grafana, Monitoring Ingress & Windows Hosts.
# Stack 3 (Continuous Development / Deployment for Autonomous SRE Co-Pilot Architecture):
#   - Host Docker : Ollama (qwen3:8b + RTX 4050)
#   - K8s Core    : Ingress Nginx, kube-system (metrics-server), ArgoCD.
#   - K8s DevOps  : MinIO (S3 Backend) + HashiCorp Vault di namespace 'devops'
#   - K8s AI-Infra: PostgreSQL (pgvector), PgAdmin 4, Redis, Langfuse
#   - K8s Apps    : Node.js (RAG + MCP SRE Agent Tools) di dev-apps
# ==============================================================================
param (
    [switch]$AiOnly,
    [switch]$WithMonitoring
)

$ErrorActionPreference = "Stop"

function Write-Phase {
    param([string]$Message)
    Write-Host "`n==================================================================" -ForegroundColor Cyan
    Write-Host " $Message" -ForegroundColor Cyan
    Write-Host "==================================================================" -ForegroundColor Cyan
}

function Write-Log {
    param (
        [Parameter(Mandatory=$true)]
        [string]$Message,
        [System.ConsoleColor]$ForegroundColor = [System.ConsoleColor]::White
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$timestamp] $Message" -ForegroundColor $ForegroundColor
}

function Get-RequiredEnv {
    param([Parameter(Mandatory=$true)][string]$Key)
    $val = [Environment]::GetEnvironmentVariable($Key, "Process")
    if ([string]::IsNullOrWhiteSpace($val)) {
        Write-Log "[ERROR] The required variable '$Key' is missing or empty in the .env file!" -ForegroundColor Red
        exit 1
    }
    return $val
}

function Assert-KubeApiHealthy {
    param([int]$MaxAttempts = 12, [int]$DelaySeconds = 5)
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $null = cmd /c "kubectl --request-timeout=10s get --raw=/readyz 2>nul"
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        Write-Log "Waiting for Kubernetes API server to respond ($attempt/$MaxAttempts)..." -ForegroundColor Yellow
        Start-Sleep -Seconds $DelaySeconds
    }
    return $false
}

$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $ProjectRoot

# ==============================================================================
# PHASE 0 : ENVIRONMENT (.env), CLI VALIDATION & 3-TIER BINARY CACHE
# ==============================================================================
Write-Phase "PHASE 0 : ENVIRONMENT, CLI VALIDATION & 3-TIER BINARY CACHE"

$envFilePath = Join-Path $ProjectRoot ".env"
if (Test-Path $envFilePath) {
    Write-Log "Loading environment variables from $envFilePath..." -ForegroundColor Cyan
    $envContentRaw = Get-Content $envFilePath -Raw

    Get-Content $envFilePath | ForEach-Object {
        $line = $_.Trim()
        if ($line -and -not $line.StartsWith("#") -and ($line -match '^[A-Za-z_][A-Za-z0-9_]*=(.*)$')) {
            $parts = $line -split "=", 2
            if ($parts.Length -eq 2) {
                $cleanVal = $parts[1].Trim().Trim('"').Trim("'")
                [Environment]::SetEnvironmentVariable($parts[0].Trim(), $cleanVal, "Process")
            }
        }
    }

    if ($envContentRaw -match '([0-9]{8,12}:[A-Za-z0-9_-]{30,})') {
        [Environment]::SetEnvironmentVariable("TELEGRAM_BOT_TOKEN", $matches[1], "Process")
    }
    if ($envContentRaw -match 'chatId\s*=\s*"([^"]+)"') {
        [Environment]::SetEnvironmentVariable("TELEGRAM_CHAT_ID", $matches[1], "Process")
    }
    if (-not $env:WEBHOOK_PROXY_URL -and ($envContentRaw -match '(https://smee\.io/[A-Za-z0-9]+)')) {
        [Environment]::SetEnvironmentVariable("WEBHOOK_PROXY_URL", $matches[1], "Process")
    }
    if ($envContentRaw -match '(?s)(\{\s*"unseal_keys_b64".*?"root_token"\s*:\s*"[^"]+"\s*\})') {
        [Environment]::SetEnvironmentVariable("VAULT_BACKUP_JSON", $matches[1], "Process")
    }

    Write-Log "[OK] .env loaded successfully." -ForegroundColor Green
} else {
    Write-Log "[ERROR] .env file not found at $envFilePath!" -ForegroundColor Red
    exit 1
}

$KubeContext    = Get-RequiredEnv "KUBE_CONTEXT"
$MonNs          = Get-RequiredEnv "NAMESPACE"
$MinioNs        = if ($env:MINIO_NAMESPACE) { $env:MINIO_NAMESPACE } else { "devops" }
$AppNs          = "dev-apps"

$HostJenkins    = if ($env:HOST_JENKINS) { $env:HOST_JENKINS } else { "jenkins.local" }
$HostNexus      = if ($env:HOST_NEXUS) { $env:HOST_NEXUS } else { "nexus.local" }
$HostSonarQube  = if ($env:HOST_SONARQUBE) { $env:HOST_SONARQUBE } else { "sonarqube.local" }
$HostPgAdmin    = if ($env:HOST_PGADMIN) { $env:HOST_PGADMIN } else { "pgadmin.local" }
$HostVault      = if ($env:HOST_VAULT) { $env:HOST_VAULT } else { "vault.local" }
$HostAppDev     = if ($env:HOST_APP_DEV) { $env:HOST_APP_DEV } else { "node-app-dev.local" }
$HostAppStaging = if ($env:HOST_APP_STAGING) { $env:HOST_APP_STAGING } else { "node-app-staging.local" }
$HostAppProd    = if ($env:HOST_APP_PROD) { $env:HOST_APP_PROD } else { "node-app-prod.local" }

$HostArgoCD     = Get-RequiredEnv "HOST_ARGOCD"
$HostThanos     = Get-RequiredEnv "HOST_THANOS"
$HostGrafana    = Get-RequiredEnv "HOST_GRAFANA"
$HostMinio      = Get-RequiredEnv "HOST_MINIO"

$JenkinsUser    = Get-RequiredEnv "JENKINS_USER"
$JenkinsEnvPass = Get-RequiredEnv "JENKINS_PASSWORD"
$NexusPass      = Get-RequiredEnv "NEXUS_PASSWORD"
$SonarPass      = Get-RequiredEnv "SONAR_PASSWORD"
$PgPass         = Get-RequiredEnv "POSTGRES_PASSWORD"
$ArgoPass       = Get-RequiredEnv "ARGOCD_PASSWORD"
$PgAdminEmail   = Get-RequiredEnv "PGADMIN_EMAIL"
$PgAdminPass    = Get-RequiredEnv "PGADMIN_PASSWORD"
$MonMinioUser   = Get-RequiredEnv "MINIO_ROOT_USER"
$MonMinioPass   = Get-RequiredEnv "MINIO_ROOT_PASSWORD"
$MonMinioBucket = Get-RequiredEnv "MINIO_BUCKET"
$GrafanaPass    = Get-RequiredEnv "GRAFANA_PASSWORD"

$RequiredTools = @("docker", "kubectl", "helm")
foreach ($tool in $RequiredTools) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Log "[ERROR] Tool '$tool' tidak ditemukan di PATH." -ForegroundColor Red
        exit 1
    }
}

docker info > $null 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Log "[ERROR] Docker Desktop is not running." -ForegroundColor Red
    exit 1
}
Write-Log "[OK] Docker Engine and CLI are ready." -ForegroundColor Green

$binFolderPath = Join-Path $ProjectRoot "bin"
if (-not (Test-Path -Path $binFolderPath -PathType Container)) {
    New-Item -ItemType Directory -Path $binFolderPath -Force | Out-Null
}

if (-not $AiOnly) {
    $requiredBinaries = @(
        "docker-24.0.9.tgz",
        "buildx-v0.14.0.linux-amd64",
        "kubectl",
        "argocd-linux-amd64",
        "sonar-scanner-cli-5.0.1.3006-linux.zip",
        "terraform_1.9.0_linux_amd64.zip"
    )

    $binaryUrls = @{
        "docker-24.0.9.tgz"                        = "https://download.docker.com/linux/static/stable/x86_64/docker-24.0.9.tgz"
        "buildx-v0.14.0.linux-amd64"               = "https://github.com/docker/buildx/releases/download/v0.14.0/buildx-v0.14.0.linux-amd64"
        "kubectl"                                  = "https://dl.k8s.io/release/v1.30.0/bin/linux/amd64/kubectl"
        "argocd-linux-amd64"                       = "https://github.com/argoproj/argo-cd/releases/download/v3.6.1/argocd-linux-amd64"
        "sonar-scanner-cli-5.0.1.3006-linux.zip"   = "https://binaries.sonarsource.com/Distribution/sonar-scanner-cli/sonar-scanner-cli-5.0.1.3006-linux.zip"
        "terraform_1.9.0_linux_amd64.zip"          = "https://releases.hashicorp.com/terraform/1.9.0/terraform_1.9.0_linux_amd64.zip"
    }

    $missingFiles = $requiredBinaries | Where-Object { -not (Test-Path (Join-Path $binFolderPath $_)) }
    if ($missingFiles.Count -gt 0) {
        Write-Log "[WARN] Missing binaries in bin/. Checking local Nexus -> Downloads -> Internet..." -ForegroundColor Yellow
        $nexusRawBase   = "http://127.0.0.1:8082/repository/raw-binaries"
        $fallbackSource = Join-Path $env:USERPROFILE "Downloads"

        foreach ($miss in $missingFiles) {
            $destPath = Join-Path $binFolderPath $miss

            $nexusCode = cmd /c "curl.exe -s -o nul -w %{http_code} ""$nexusRawBase/$miss"" 2>nul"
            if ($nexusCode -and $nexusCode.Trim() -eq "200") {
                Write-Log "Pulling $miss from local Nexus cache..." -ForegroundColor Cyan
                curl.exe -fsSL "$nexusRawBase/$miss" -o "$destPath"
                continue
            }

            $possibleSource = Join-Path $fallbackSource $miss
            if (Test-Path $possibleSource) {
                Write-Log "Auto-copying $miss from Downloads..." -ForegroundColor Cyan
                Copy-Item -Path $possibleSource -Destination $destPath -Force
                continue
            }

            if ($binaryUrls.ContainsKey($miss)) {
                Write-Log "Downloading $miss from official release..." -ForegroundColor Cyan
                curl.exe -fsSL "$($binaryUrls[$miss])" -o "$destPath"
            }
        }

        $stillMissing = $requiredBinaries | Where-Object { -not (Test-Path (Join-Path $binFolderPath $_)) }
        if ($stillMissing.Count -gt 0) {
            Write-Log "[ERROR] Required binaries still missing in '$binFolderPath': $($stillMissing -join ', ')" -ForegroundColor Red
            exit 1
        }
    }
    Write-Log "[OK] All required binaries are complete and verified." -ForegroundColor Green
} else {
    Write-Log "[SKIP] Skipping 3-Tier Binary Cache (-AiOnly active)." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 1 : DOCKER COMPOSE SERVICES (Jenkins, PostgreSQL, Nexus, SonarQube)
# ==============================================================================
$jenkinsInitPass = "Skipped (-AiOnly active)"
if (-not $AiOnly) {
    Write-Phase "PHASE 1 : DOCKER COMPOSE SERVICES"

    if (-not [string]::IsNullOrWhiteSpace($env:DOCKER_USER) -and -not [string]::IsNullOrWhiteSpace($env:DOCKER_PASS)) {
        Write-Log "Logging in to Docker Hub as $($env:DOCKER_USER)..." -ForegroundColor Cyan
        $env:DOCKER_PASS | docker login --username $env:DOCKER_USER --password-stdin | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Log "[ERROR] Docker login failed!" -ForegroundColor Red
            exit 1
        }
        Write-Log "[OK] Docker login successful!" -ForegroundColor Green
    }

    $null = cmd /c "docker run --rm -v npm_jenkins_home:/var/jenkins_home alpine chown -R 1000:1000 /var/jenkins_home 2>nul"
    $null = cmd /c "docker run --rm -v nexus_data:/nexus-data alpine chown -R 200:200 /nexus-data 2>nul"

    docker compose -f config/docker-compose.yml --env-file $envFilePath build jenkins
    docker compose -f config/docker-compose.yml --env-file $envFilePath up -d

    Start-Sleep -Seconds 15

    $jenkinsId = docker ps -q --filter "name=jenkins"
    $jenkinsInitPass = ""
    if ($jenkinsId) {
        $rawPass = cmd /c "docker exec $jenkinsId sh -c ""if [ -f /var/jenkins_home/secrets/initialAdminPassword ]; then cat /var/jenkins_home/secrets/initialAdminPassword; fi"" 2>nul"
        if ($rawPass) { $jenkinsInitPass = ($rawPass | Out-String).Trim() }
    }
    if ([string]::IsNullOrWhiteSpace($jenkinsInitPass)) {
        $jenkinsInitPass = "Initialized via JCasC (User: $JenkinsUser / Pass: $JenkinsEnvPass)"
    }
} else {
    Write-Log "[SKIP] Skipping Docker Compose CI/CD services (-AiOnly active)." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 2 : HOST OLLAMA (Docker Desktop) - SELALU JALAN
# ==============================================================================
Write-Phase "PHASE 2 : HOST OLLAMA (Docker Desktop)"

$ollamaRunning = docker ps --filter "name=ollama-llm" --format "{{.Names}}"
if (-not $ollamaRunning) {
    Write-Log "Running the Ollama-LLM Container" -ForegroundColor Yellow
    docker start ollama-llm 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        docker run -d --gpus all --restart unless-stopped --name ollama-llm -p 11434:11434 -v ollama_models:/root/.ollama ollama/ollama:latest | Out-Null
    }
}
Write-Log "[OK] Container ollama-llm is ready on http://host.docker.internal:11434." -ForegroundColor Green


# ==============================================================================
# PHASE 3 : NEXUS REPOSITORY, BINARY UPLOADS & INGRESS BRIDGE
# ==============================================================================
if (-not $AiOnly) {
    Write-Phase "PHASE 3 : NEXUS REPOSITORY & BINARY UPLOADS"

    $ProgressPreference = 'SilentlyContinue'
    $nexusUrl = "http://127.0.0.1:8082"
    $repoName = "raw-binaries"

    $nexusReady = $false
    for ($i = 1; $i -le 30; $i++) {
        try {
            Invoke-RestMethod -Uri "$nexusUrl/service/rest/v1/status" -Method Get -TimeoutSec 5 -ErrorAction Stop | Out-Null
            $nexusReady = $true
            Write-Log "[OK] Nexus 3 is up and ready!" -ForegroundColor Green
            break
        } catch {
            Start-Sleep -Seconds 5
            Write-Log "Attempting to connect to Nexus ($i/30)..." -ForegroundColor DarkGray
        }
    }

    if (-not $nexusReady) {
        Write-Log "[ERROR] Nexus failed to respond in time." -ForegroundColor Red
        exit 1
    }

    $base64AuthInfo = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes(("admin:{0}" -f $NexusPass)))
    $headers = @{
        Authorization  = ("Basic {0}" -f $base64AuthInfo)
        "Content-Type" = "application/json"
    }

    try {
        Invoke-RestMethod -Uri "$nexusUrl/service/rest/v1/repositories" -Method Get -Headers $headers -ErrorAction Stop | Out-Null
    } catch {
        $nexusContainerId = docker ps -q --filter "name=nexus"
        if ($nexusContainerId) {
            $initNexusPass = cmd /c "docker exec $nexusContainerId cat /nexus-data/admin.password 2>nul"
            if ($initNexusPass) {
                $initNexusPass = ($initNexusPass | Out-String).Trim()
                $initBase64 = [Convert]::ToBase64String([System.Text.Encoding]::ASCII.GetBytes(("admin:{0}" -f $initNexusPass)))
                $initHeaders = @{ Authorization = ("Basic {0}" -f $initBase64); "Content-Type" = "text/plain" }
                Invoke-RestMethod -Uri "$nexusUrl/service/rest/v1/security/users/admin/change-password" -Method Put -Headers $initHeaders -Body $NexusPass -ErrorAction Stop | Out-Null
                $eulaBody = @{ accepted = $true } | ConvertTo-Json
                Invoke-RestMethod -Uri "$nexusUrl/service/rest/v1/system/eula" -Method Post -Headers $headers -Body $eulaBody -ErrorAction SilentlyContinue | Out-Null
                Start-Sleep -Seconds 2
            }
        }
    }

    $repoPayload = @{
        name    = $repoName
        online  = $true
        storage = @{
            blobStoreName               = "default"
            strictContentTypeValidation = $false
            writePolicy                 = "ALLOW"
        }
        raw = @{ contentDisposition = "ATTACHMENT" }
    } | ConvertTo-Json -Depth 10

    try {
        Invoke-RestMethod -Uri "$nexusUrl/service/rest/v1/repositories/raw/hosted" -Method Post -Headers $headers -Body $repoPayload -ErrorAction Stop | Out-Null
        Write-Log "[OK] Repository '$repoName' created via API." -ForegroundColor Green
    } catch {
        Write-Log "[OK] Repository '$repoName' already exists. Checking artifacts..." -ForegroundColor Green
    }

    if (Test-Path $binFolderPath) {
        $files = Get-ChildItem -Path $binFolderPath -File
        foreach ($file in $files) {
            $uploadUrl  = "$nexusUrl/repository/$repoName/$($file.Name)"
            $existsCode = cmd /c "curl.exe -s -o nul -w %{http_code} -u ""admin:$NexusPass"" ""$uploadUrl"" 2>nul"
            if ($existsCode -and $existsCode.Trim() -eq "200") {
                Write-Log "[SKIP] $($file.Name) already exists in Nexus." -ForegroundColor DarkGray
                continue
            }

            Write-Log "Uploading $($file.Name) to Nexus..." -ForegroundColor Yellow
            curl.exe --silent --show-error --fail -u "admin:$NexusPass" -T "$($file.FullName)" "$uploadUrl" 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0) {
                Write-Log "[OK] Uploaded $($file.Name)." -ForegroundColor Green
            }
        }
    }
    $ProgressPreference = 'Continue'

    # INGRESS BRIDGE UNTUK DOCKER COMPOSE SERVICES (Jenkins, Nexus, SonarQube)
    Write-Log "Configuring Ingress routing for Docker Compose services (Jenkins, Nexus, SonarQube)..." -ForegroundColor Cyan

    $DockerHostIp = (Resolve-DnsName -Name "host.docker.internal" -Type A -ErrorAction SilentlyContinue | Select-Object -First 1).IPAddress
    if ([string]::IsNullOrWhiteSpace($DockerHostIp)) {
        $DockerHostIp = "192.168.65.254"
    }

    $ComposeIngressDir = Join-Path $ProjectRoot "k8s\compose-ingress"
    if (-not (Test-Path $ComposeIngressDir)) {
        New-Item -ItemType Directory -Path $ComposeIngressDir -Force | Out-Null
    }

    $ComposeBridgePath = Join-Path $ComposeIngressDir "docker-compose-ingress.yaml"
    $ComposeBridgeContent = @"
apiVersion: v1
kind: Service
metadata:
  name: ext-jenkins
  namespace: ingress-nginx
spec:
  ports:
    - name: http
      port: 8080
      targetPort: 8080
---
apiVersion: v1
kind: Endpoints
metadata:
  name: ext-jenkins
  namespace: ingress-nginx
subsets:
  - addresses:
      - ip: $DockerHostIp
    ports:
      - name: http
        port: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: ext-nexus
  namespace: ingress-nginx
spec:
  ports:
    - name: http
      port: 8082
      targetPort: 8082
---
apiVersion: v1
kind: Endpoints
metadata:
  name: ext-nexus
  namespace: ingress-nginx
subsets:
  - addresses:
      - ip: $DockerHostIp
    ports:
      - name: http
        port: 8082
---
apiVersion: v1
kind: Service
metadata:
  name: ext-sonarqube
  namespace: ingress-nginx
spec:
  ports:
    - name: http
      port: 9002
      targetPort: 9002
---
apiVersion: v1
kind: Endpoints
metadata:
  name: ext-sonarqube
  namespace: ingress-nginx
subsets:
  - addresses:
      - ip: $DockerHostIp
    ports:
      - name: http
        port: 9002
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: docker-compose-ingress
  namespace: ingress-nginx
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: "0"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "600"
spec:
  ingressClassName: nginx
  rules:
    - host: $HostJenkins
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ext-jenkins
                port:
                  number: 8080
    - host: $HostNexus
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ext-nexus
                port:
                  number: 8082
    - host: $HostSonarQube
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ext-sonarqube
                port:
                  number: 9002
"@
    Set-Content -Path $ComposeBridgePath -Value $ComposeBridgeContent -Encoding UTF8
    kubectl apply -f $ComposeBridgePath | Out-Null
    Write-Log "[OK] Docker Compose Ingress applied ($HostJenkins, $HostNexus, $HostSonarQube -> $DockerHostIp)." -ForegroundColor Green
} else {
    Write-Log "[SKIP] Skipping Nexus & Compose Ingress Bridge (-AiOnly active)." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 4 : KUBERNETES CLUSTER VALIDATION, INGRESS-NGINX & METRICS-SERVER
# ==============================================================================
Write-Phase "PHASE 4 : KUBERNETES VALIDATION, INGRESS-NGINX & METRICS-SERVER"

kubectl config use-context $KubeContext | Out-Null
if (-not (Assert-KubeApiHealthy)) {
    Write-Log "[ERROR] Kubernetes cluster ($KubeContext) tidak merespons." -ForegroundColor Red
    exit 1
}
Write-Log "[OK] Connected to Kubernetes context: $KubeContext" -ForegroundColor Green

foreach ($coreNs in @("ingress-nginx", "argocd", $MinioNs, $MonNs, $AppNs)) {
    kubectl create namespace $coreNs --dry-run=client -o yaml | kubectl apply -f - | Out-Null
}

helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx --force-update | Out-Null
helm repo add argo https://argoproj.github.io/argo-helm --force-update | Out-Null
helm repo update | Out-Null

$null = cmd /c "kubectl delete validatingwebhookconfiguration ingress-nginx-admission --ignore-not-found=true 2>nul"

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
    --namespace ingress-nginx `
    --create-namespace `
    --set controller.service.type=LoadBalancer `
    --wait --timeout 5m
Write-Log "[OK] Ingress-Nginx Controller ready in namespace 'ingress-nginx'." -ForegroundColor Green

Write-Log "Deploying & patching Metrics-Server for HPA and resource metrics..." -ForegroundColor Cyan
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml | Out-Null

$msArgs = cmd /c "kubectl get deployment metrics-server -n kube-system -o jsonpath={.spec.template.spec.containers[0].args} 2>nul"
if ($msArgs -notmatch "--kubelet-insecure-tls") {
    $msPatchFile = Join-Path $ProjectRoot "metrics-server-patch.json"
    '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' | Out-File -FilePath $msPatchFile -Encoding ascii
    kubectl patch deployment metrics-server -n kube-system --type=json --patch-file $msPatchFile | Out-Null
    Remove-Item $msPatchFile -ErrorAction SilentlyContinue
    Write-Log "[OK] Patched metrics-server with --kubelet-insecure-tls." -ForegroundColor Green
} else {
    Write-Log "[OK] metrics-server already configured with --kubelet-insecure-tls." -ForegroundColor Green
}

# Re-apply Docker Compose Ingress setelah Ingress-Nginx Controller benar-benar ready
$ComposeBridgePath = Join-Path $ProjectRoot "k8s\compose-ingress\docker-compose-ingress.yaml"
if (Test-Path $ComposeBridgePath) {
    kubectl apply -f $ComposeBridgePath | Out-Null
    Write-Log "[OK] Docker Compose Ingress re-applied ($HostJenkins, $HostNexus, $HostSonarQube)." -ForegroundColor Green
}

kubectl rollout status deployment/metrics-server -n kube-system --timeout=120s | Out-Null
Write-Log "[OK] Metrics-Server ready in namespace 'kube-system'." -ForegroundColor Green


# ==============================================================================
# PHASE 5 : ARGO CD SETUP + INGRESS
# ==============================================================================
Write-Phase "PHASE 5 : ARGO CD SETUP, CRD FIX & INGRESS"

if (-not (Assert-KubeApiHealthy)) {
    Write-Log "[ERROR] Kubernetes cluster ($KubeContext) tidak merespons sebelum Phase 4." -ForegroundColor Red
    exit 1
}

$ArgoManifestsDir = Join-Path $ProjectRoot "k8s\argocd"
if (-not (Test-Path $ArgoManifestsDir)) {
    New-Item -ItemType Directory -Path $ArgoManifestsDir -Force | Out-Null
}

$ArgoValuesPath = Join-Path $ArgoManifestsDir "argocd-values.yaml"
$ArgoValuesContent = @"
configs:
  params:
    server.insecure: true

dex:
  enabled: false

notifications:
  enabled: false

applicationSet:
  enabled: false

controller:
  resources:
    requests:
      memory: "256Mi"
    limits:
      memory: "512Mi"

server:
  resources:
    requests:
      memory: "128Mi"
    limits:
      memory: "256Mi"

repoServer:
  resources:
    requests:
      memory: "128Mi"
    limits:
      memory: "256Mi"
"@
Set-Content -Path $ArgoValuesPath -Value $ArgoValuesContent -Encoding UTF8

$isHelmArgo = cmd /c "helm status argocd -n argocd 2>nul"
if ($LASTEXITCODE -ne 0) {
    $null = cmd /c "kubectl delete deploy,sts,svc,cm -l app.kubernetes.io/part-of=argocd -n argocd --ignore-not-found=true 2>nul"
}

Write-Log "Deploying Argo CD via Helm into namespace 'argocd'..." -ForegroundColor Cyan
helm upgrade --install argocd argo/argo-cd `
    --namespace argocd `
    --create-namespace `
    -f $ArgoValuesPath `
    --wait --timeout 10m

$argocdPass = Get-RequiredEnv "ARGOCD_PASSWORD"
$bcryptOutput = kubectl exec -n argocd deploy/argocd-server -- argocd account bcrypt --password $argocdPass
$bcryptHash   = ($bcryptOutput | Select-Object -Last 1).Trim()
$encodedHash  = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($bcryptHash))
$encodedMtime = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")))
$patchContent = "{ `"data`": { `"admin.password`": `"$encodedHash`", `"admin.passwordMtime`": `"$encodedMtime`" } }"
$patchFile    = Join-Path $ProjectRoot "argo-patch.json"
$patchContent | Out-File -FilePath $patchFile -Encoding ascii
kubectl patch secret argocd-secret -n argocd --type='merge' --patch-file $patchFile | Out-Null
Remove-Item $patchFile -ErrorAction SilentlyContinue
$null = cmd /c "kubectl delete secret argocd-initial-admin-secret -n argocd --ignore-not-found=true 2>nul"

# Pastikan Application self-managed 'argocd' tidak tertinggal (ArgoCD dikelola via Helm)
$null = cmd /c "kubectl delete application argocd -n argocd --ignore-not-found=true 2>nul"

$ArgoIngressPath = Join-Path $ArgoManifestsDir "argocd-ingress.yaml"
$ArgoIngressContent = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: argocd-ingress
  namespace: argocd
  annotations:
    nginx.ingress.kubernetes.io/backend-protocol: "HTTP"
spec:
  ingressClassName: nginx
  rules:
    - host: $HostArgoCD
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: argocd-server
                port:
                  number: 80
"@
Set-Content -Path $ArgoIngressPath -Value $ArgoIngressContent -Encoding UTF8
kubectl apply -f $ArgoIngressPath | Out-Null

kubectl rollout restart deploy/argocd-server -n argocd | Out-Null
kubectl rollout status deploy/argocd-server -n argocd --timeout=120s

# Daftarkan & trigger sync semua aplikasi ArgoCD dari application.yaml
$AppManifest = Join-Path $ProjectRoot "k8s\argocd\application.yaml"
if (Test-Path $AppManifest) {
    Write-Log "Mendaftarkan ArgoCD Applications dari $AppManifest..." -ForegroundColor Cyan
    kubectl apply -f $AppManifest | Out-Null
    Write-Log "[OK] ArgoCD Applications (node-app-dev, staging, prod) terdaftar (auto-sync aktif)." -ForegroundColor Green
} else {
    Write-Log "[WARN] Manifest tidak ditemukan di $AppManifest, melewati registrasi aplikasi." -ForegroundColor Yellow
}

# ==============================================================================
# PHASE 6 : PGADMIN SETUP IN MONITORING NAMESPACE ($MonNs)
# ==============================================================================
Write-Phase "PHASE 6 : PGADMIN SETUP IN NAMESPACE '$MonNs'"

kubectl create namespace $MonNs --dry-run=client -o yaml | kubectl apply -f - | Out-Null

# Auto-load server config PostgreSQL ke PGAdmin (servers.json)
$PgServersJsonPath = Join-Path $ProjectRoot "config\postgres17-connect.json"
if (-not (Test-Path $PgServersJsonPath)) {
    $PgServersJsonPath = Join-Path $ProjectRoot "postgres17-connect.json"
}

$PgServersArgs = @()
if (Test-Path $PgServersJsonPath) {
    $PgServersJsonHelmPath = $PgServersJsonPath -replace '\\', '/'
    Write-Log "Memuat config server PostgreSQL dari $PgServersJsonPath..." -ForegroundColor Cyan
    $PgServersArgs = @("--set-file", "serverDefinitions.servers\.json=$PgServersJsonHelmPath")
} else {
    Write-Log "[WARN] postgres17-connect.json tidak ditemukan, PGAdmin dipasang tanpa preset server." -ForegroundColor Yellow
}

helm repo add runix https://helm.runix.net --force-update | Out-Null
helm repo update | Out-Null
helm upgrade --install pgadmin runix/pgadmin4 -n $MonNs `
    --set env.email="$PgAdminEmail" `
    --set env.password="$PgAdminPass" `
    --set service.type=LoadBalancer `
    --set service.port=8081 `
    @PgServersArgs `
    --wait --timeout 180s | Out-Null
Write-Log "[OK] PGAdmin deployed in namespace '$MonNs' (http://localhost:8081)." -ForegroundColor Green

$PgAdminIngressPath = Join-Path $ProjectRoot "k8s\pgadmin-ingress.yaml"
$PgAdminIngressContent = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: pgadmin-ingress
  namespace: $MonNs
spec:
  ingressClassName: nginx
  rules:
    - host: $HostPgAdmin
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: pgadmin-pgadmin4
                port:
                  number: 8081
"@
Set-Content -Path $PgAdminIngressPath -Value $PgAdminIngressContent -Encoding UTF8
kubectl apply -f $PgAdminIngressPath | Out-Null
Write-Log "[OK] PGAdmin Ingress configured at http://$HostPgAdmin." -ForegroundColor Green

# ==============================================================================
# PHASE 7 : HASHICORP VAULT IN '$MinioNs' (Idempotent Deploy, Auto-Unseal & Secret Sync)
# ==============================================================================
$vaultRootToken = "Skipped (-AiOnly active)"
if (-not $AiOnly) {
    Write-Phase "PHASE 7 : HASHICORP VAULT (NAMESPACE: $MinioNs)"

    $keyFile = Join-Path $ProjectRoot "vault-keys.json"

    kubectl create namespace $MinioNs --dry-run=client -o yaml | kubectl apply -f - | Out-Null
    helm repo add hashicorp https://helm.releases.hashicorp.com --force-update | Out-Null
    helm repo update | Out-Null

    helm upgrade --install vault hashicorp/vault -n $MinioNs `
        --set "server.dev.enabled=false" `
        --set "server.dataStorage.enabled=true" `
        --set "server.dataStorage.size=1Gi" `
        --set "injector.enabled=true" `
        --set "ui.enabled=true" `
        --set "ui.serviceType=LoadBalancer" `
        --set "ui.externalPort=8200" | Out-Null

    $vaultPodReady = $false
    for ($i = 1; $i -le 60; $i++) {
        $podPhase = cmd /c "kubectl get pod vault-0 -n $MinioNs -o jsonpath={.status.phase} 2>nul"
        if ($podPhase -and $podPhase.Trim() -eq "Running") {
            $vaultPodReady = $true
            break
        }
        Start-Sleep -Seconds 3
    }
    if (-not $vaultPodReady) {
        Write-Log "[ERROR] Vault pod 'vault-0' di namespace '$MinioNs' did not reach Running state." -ForegroundColor Red
        exit 1
    }

    Start-Sleep -Seconds 5
    $vaultStatusJson = cmd /c "kubectl exec -n $MinioNs vault-0 -- vault status -format=json 2>nul"
    $vaultStatus     = ($vaultStatusJson -join "`n") | ConvertFrom-Json

    if (-not $vaultStatus.initialized) {
        kubectl exec -n $MinioNs vault-0 -- vault operator init -key-shares=1 -key-threshold=1 -format=json | Out-File -FilePath $keyFile -Encoding utf8
    } elseif (-not (Test-Path $keyFile) -and (-not [string]::IsNullOrWhiteSpace($env:VAULT_BACKUP_JSON))) {
        $env:VAULT_BACKUP_JSON | Out-File -FilePath $keyFile -Encoding utf8
    }

    $vaultKeys      = Get-Content $keyFile | ConvertFrom-Json
    $unsealKey      = $vaultKeys.unseal_keys_b64[0]
    $vaultRootToken = $vaultKeys.root_token

    $vaultStatusJson = cmd /c "kubectl exec -n $MinioNs vault-0 -- vault status -format=json 2>nul"
    $vaultStatus     = ($vaultStatusJson -join "`n") | ConvertFrom-Json
    if ($vaultStatus.sealed) {
        kubectl exec -n $MinioNs vault-0 -- vault operator unseal $unsealKey | Out-Null
    }

    kubectl exec -n $MinioNs vault-0 -- vault login $vaultRootToken | Out-Null
    $secretsListJson = cmd /c "kubectl exec -n $MinioNs vault-0 -- vault secrets list -format=json 2>nul"
    $secretsList     = ($secretsListJson -join "`n") | ConvertFrom-Json
    if (-not $secretsList.'secret/') {
        kubectl exec -n $MinioNs vault-0 -- vault secrets enable -path=secret -version=2 kv | Out-Null
    }

    $secretsMap = @{
        "secret/database/postgres"      = @{ username = "postgres"; password = "$PgPass" }
        "secret/pgadmin"                = @{ admin_email = "$PgAdminEmail"; admin_password = "$PgAdminPass" }
        "secret/minio"                  = @{ root_user = "$MonMinioUser"; root_password = "$MonMinioPass" }
        "secret/grafana"                = @{ admin_user = "admin"; admin_password = "$GrafanaPass"; url = "http://$HostGrafana" }
        "secret/artemis"                = @{ admin_user = "$env:ARTEMIS_USER"; admin_password = "$env:ARTEMIS_PASSWORD" }
        "secret/nexus"                  = @{ admin_user = "admin"; admin_password = "$NexusPass" }
        "secret/argocd"                 = @{ admin_user = "admin"; admin_password = "$ArgoPass" }
        "secret/jenkins/admin"          = @{ admin_user = "$JenkinsUser"; admin_password = "$JenkinsEnvPass" }
        "secret/jenkins/github"         = @{ username = "$env:GITHUB_USER"; token = "$env:GITHUB_TOKEN" }
        "secret/jenkins/dockerhub"      = @{ username = "$env:DOCKER_USER"; password = "$env:DOCKER_PASS" }
        "secret/jenkins/telegram"       = @{ bot_token = "$env:TELEGRAM_BOT_TOKEN"; chat_id = "$env:TELEGRAM_CHAT_ID" }
        "secret/jenkins/github-webhook" = @{ repo_url = "https://github.com/ku12nia/npm"; webhook_proxy_url = "$env:WEBHOOK_PROXY_URL" }
    }
    foreach ($path in $secretsMap.Keys) {
        $pairs = $secretsMap[$path]
        $kvArgs = @("kv", "put", $path)
        $hasValues = $false
        foreach ($k in $pairs.Keys) {
            $val = $pairs[$k]
            if (-not [string]::IsNullOrEmpty($val)) {
                $kvArgs += "$k=$val"
                $hasValues = $true
            }
        }
        if ($hasValues) {
            kubectl exec -n $MinioNs vault-0 -- vault @kvArgs | Out-Null
        }
    }
    Write-Log "[OK] Vault ready in '$MinioNs' and credentials synced from .env." -ForegroundColor Green

    $VaultIngressPath = Join-Path $ProjectRoot "k8s\vault-ingress.yaml"
    $VaultIngressContent = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: vault-ingress
  namespace: $MinioNs
  annotations:
    nginx.ingress.kubernetes.io/backend-protocol: "HTTP"
spec:
  ingressClassName: nginx
  rules:
    - host: $HostVault
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: vault
                port:
                  number: 8200
"@
    Set-Content -Path $VaultIngressPath -Value $VaultIngressContent -Encoding UTF8
    kubectl apply -f $VaultIngressPath | Out-Null
    Write-Log "[OK] Vault UI Ingress configured at http://$HostVault (NS: $MinioNs)." -ForegroundColor Green
} else {
    Write-Log "[SKIP] Skipping HashiCorp Vault (-AiOnly active)." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 8 : AUTOMATED SONARQUBE CONFIGURATION & TOKEN GENERATION
# ==============================================================================
if (-not $AiOnly) {
    Write-Phase "PHASE 8 : AUTOMATED SONARQUBE CONFIGURATION"

    $sonarUrl = "http://localhost:9002"
    $username = "admin"

    $isUp = $false
    for ($retryCount = 1; $retryCount -le 30; $retryCount++) {
        try {
            $response = Invoke-RestMethod -Uri "$sonarUrl/api/system/status" -Method Get -TimeoutSec 5
            if ($response.status -eq "UP") {
                $isUp = $true
                break
            }
        } catch {
            Start-Sleep -Seconds 5
        }
    }
    if (-not $isUp) { Write-Log "[ERROR] SonarQube failed to respond in time." -ForegroundColor Red; exit 1 }

    $authString     = "{0}:{1}" -f $username, $SonarPass
    $base64AuthInfo = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($authString))
    $headers        = @{ Authorization = "Basic $base64AuthInfo" }
    try {
        Invoke-RestMethod -Uri "$sonarUrl/api/authentication/validate" -Method Get -Headers $headers -ErrorAction Stop | Out-Null
    } catch {
        $defaultAuthString = "{0}:admin" -f $username
        $defaultBase64     = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($defaultAuthString))
        $defaultHeaders    = @{ Authorization = "Basic $defaultBase64" }
        $body              = @{ login = "admin"; previousPassword = "admin"; password = $SonarPass }
        Invoke-RestMethod -Uri "$sonarUrl/api/users/change_password" -Method Post -Headers $defaultHeaders -Body $body -ContentType "application/x-www-form-urlencoded" -ErrorAction Stop | Out-Null
    }

    $projectKey  = "node-app-backend"
    $projectName = "Node JS Backend App"
    $encodedName = [uri]::EscapeDataString($projectName)
    try {
        Invoke-RestMethod -Uri "$sonarUrl/api/projects/create?project=$projectKey&name=$encodedName" -Method Post -Headers $headers -ContentType "application/x-www-form-urlencoded" -ErrorAction Stop | Out-Null
    } catch {}

    $tokenName = "jenkins-token-fixed"
    try {
        try { Invoke-RestMethod -Uri "$sonarUrl/api/user_tokens/revoke?name=$tokenName" -Method Post -Headers $headers -ErrorAction SilentlyContinue | Out-Null } catch {}
        $tokenResponse = Invoke-RestMethod -Uri "$sonarUrl/api/user_tokens/generate?name=$tokenName" -Method Post -Headers $headers -ErrorAction Stop
        $sonarToken    = $tokenResponse.token

        $envContent = Get-Content $envFilePath -Raw
        if ($envContent -match "SONAR_TOKEN=") { $envContent = $envContent -replace "SONAR_TOKEN=.*", "SONAR_TOKEN=$sonarToken" }
        else { $envContent = $envContent.TrimEnd() + "`nSONAR_TOKEN=$sonarToken" }
        Set-Content -Path $envFilePath -Value $envContent -Encoding utf8

        kubectl exec -n $MinioNs vault-0 -- vault kv put secret/sonarqube url="http://sonarqube:9000" password="$SonarPass" token="$sonarToken" | Out-Null
        Write-Log "[OK] SonarQube configured & synced to Vault ($MinioNs)." -ForegroundColor Green
    } catch {
        Write-Log "[ERROR] Failed to generate SonarQube token: $_" -ForegroundColor Red
    }
} else {
    Write-Log "[SKIP] Skipping SonarQube configuration (-AiOnly active)." -ForegroundColor Yellow
}

# ==============================================================================
# PHASE 9 : MINIO (S3 OBJECT STORAGE) DI NAMESPACE '$MinioNs'
# ==============================================================================
$MonReleaseMinio     = if ($env:RELEASE_MINIO) { $env:RELEASE_MINIO } else { "minio" }
$MonMinioEndpoint    = if ($env:MINIO_ENDPOINT) { $env:MINIO_ENDPOINT } else { "$MonReleaseMinio.$MinioNs.svc.cluster.local:9000" }
$MonMinioImg         = if ($env:MINIO_IMAGE) { $env:MINIO_IMAGE } else { "pgsty/minio:latest" }
$MonMinioCliImg      = if ($env:MINIO_CLI_IMAGE) { $env:MINIO_CLI_IMAGE } else { "amazon/aws-cli:latest" }
$MonMinioMemReq      = if ($env:MINIO_MEM_REQUEST) { $env:MINIO_MEM_REQUEST } else { "256Mi" }
$MonMinioMemLim      = if ($env:MINIO_MEM_LIMIT) { $env:MINIO_MEM_LIMIT } else { "512Mi" }

Write-Phase "PHASE 9 : MINIO (S3 OBJECT STORAGE) (NAMESPACE: $MinioNs)"

kubectl create namespace $MinioNs --dry-run=client -o yaml | kubectl apply -f - | Out-Null

$MinioManifestsDir = Join-Path $ProjectRoot "k8s\minio"
if (-not (Test-Path $MinioManifestsDir)) {
    New-Item -ItemType Directory -Path $MinioManifestsDir -Force | Out-Null
}

$MinioManifestPath = Join-Path $MinioManifestsDir "minio-stack.yaml"
$MinioManifestContent = @"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $MonReleaseMinio
  namespace: $MinioNs
spec:
  selector:
    matchLabels:
      app: $MonReleaseMinio
  strategy:
    type: Recreate
  template:
    metadata:
      labels:
        app: $MonReleaseMinio
    spec:
      containers:
        - name: minio
          image: $MonMinioImg
          args:
            - server
            - /data
            - --console-address
            - ":9001"
          env:
            - name: MINIO_ROOT_USER
              value: "$MonMinioUser"
            - name: MINIO_ROOT_PASSWORD
              value: "$MonMinioPass"
            - name: MINIO_BROWSER_REDIRECT_URL
              value: "http://$HostMinio"
          ports:
            - containerPort: 9000
              name: api
            - containerPort: 9001
              name: console
          resources:
            requests:
              memory: "$MonMinioMemReq"
            limits:
              memory: "$MonMinioMemLim"
          volumeMounts:
            - name: data
              mountPath: /data
      volumes:
        - name: data
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: $MonReleaseMinio
  namespace: $MinioNs
spec:
  selector:
    app: $MonReleaseMinio
  ports:
    - name: api
      port: 9000
      targetPort: 9000
    - name: console
      port: 9001
      targetPort: 9001
---
apiVersion: batch/v1
kind: Job
metadata:
  name: minio-create-bucket
  namespace: $MinioNs
spec:
  template:
    spec:
      restartPolicy: OnFailure
      containers:
        - name: mc
          image: $MonMinioCliImg
          env:
            - name: AWS_ACCESS_KEY_ID
              value: "$MonMinioUser"
            - name: AWS_SECRET_ACCESS_KEY
              value: "$MonMinioPass"
            - name: AWS_DEFAULT_REGION
              value: "us-east-1"
          command:
            - /bin/sh
            - -c
            - |
              until aws --endpoint-url http://$MonReleaseMinio`:9000 s3 ls; do sleep 2; done;
              aws --endpoint-url http://$MonReleaseMinio`:9000 s3 mb s3://$MonMinioBucket || true;
"@
Set-Content -Path $MinioManifestPath -Value $MinioManifestContent -Encoding UTF8

$MinioIngressPath = Join-Path $MinioManifestsDir "minio-ingress.yaml"
$MinioIngressContent = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: minio-ingress
  namespace: $MinioNs
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: "0"
    nginx.ingress.kubernetes.io/proxy-http-version: "1.1"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "600"
spec:
  ingressClassName: nginx
  rules:
    - host: $HostMinio
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $MonReleaseMinio
                port:
                  number: 9001
"@
Set-Content -Path $MinioIngressPath -Value $MinioIngressContent -Encoding UTF8

kubectl delete job minio-create-bucket -n $MinioNs --ignore-not-found | Out-Null
kubectl apply -f $MinioManifestPath | Out-Null
kubectl apply -f $MinioIngressPath | Out-Null

kubectl wait --for=condition=ready pod -l app=$MonReleaseMinio -n $MinioNs --timeout=240s
kubectl wait --for=condition=complete job/minio-create-bucket -n $MinioNs --timeout=240s
Write-Log "[OK] MinIO (S3) ready at http://$HostMinio (NS: $MinioNs)." -ForegroundColor Green

# ==============================================================================
# PHASE 10 : OBSERVABILITY STACK (Prometheus + Thanos + Grafana)
# ==============================================================================
$MonReleaseProm      = if ($env:RELEASE_PROM) { $env:RELEASE_PROM } else { "kube-prom" }
$PromReplicas        = if ($env:PROM_REPLICAS) { $env:PROM_REPLICAS } else { "1" }
$PromRetention       = if ($env:PROM_RETENTION) { $env:PROM_RETENTION } else { "6h" }
$PromCpuReq          = if ($env:PROM_CPU_REQUEST) { $env:PROM_CPU_REQUEST } else { "250m" }
$PromMemReq          = if ($env:PROM_MEM_REQUEST) { $env:PROM_MEM_REQUEST } else { "512Mi" }
$PromCpuLim          = if ($env:PROM_CPU_LIMIT) { $env:PROM_CPU_LIMIT } else { "500m" }
$PromMemLim          = if ($env:PROM_MEM_LIMIT) { $env:PROM_MEM_LIMIT } else { "1Gi" }

$MonReleaseThanos    = if ($env:RELEASE_THANOS) { $env:RELEASE_THANOS } else { "thanos" }
$ThanosRegistry      = if ($env:THANOS_IMAGE_REGISTRY) { $env:THANOS_IMAGE_REGISTRY } else { "quay.io" }
$ThanosRepo          = if ($env:THANOS_IMAGE_REPO) { $env:THANOS_IMAGE_REPO } else { "thanos/thanos" }
$ThanosTag           = if ($env:THANOS_IMAGE_TAG) { $env:THANOS_IMAGE_TAG } else { "v0.37.2" }
$ThanosStorePersist  = if ($env:THANOS_STORE_PERSISTENCE) { $env:THANOS_STORE_PERSISTENCE } else { "false" }
$ThanosCompPersist   = if ($env:THANOS_COMPACTOR_PERSISTENCE) { $env:THANOS_COMPACTOR_PERSISTENCE } else { "false" }
$ThanosQMemReq       = if ($env:THANOS_QUERY_MEM_REQUEST) { $env:THANOS_QUERY_MEM_REQUEST } else { "128Mi" }
$ThanosQMemLim       = if ($env:THANOS_QUERY_MEM_LIMIT) { $env:THANOS_QUERY_MEM_LIMIT } else { "256Mi" }
$ThanosSMemReq       = if ($env:THANOS_STORE_MEM_REQUEST) { $env:THANOS_STORE_MEM_REQUEST } else { "512Mi" }
$ThanosSMemLim       = if ($env:THANOS_STORE_MEM_LIMIT) { $env:THANOS_STORE_MEM_LIMIT } else { "1Gi" }
$ThanosCMemReq       = if ($env:THANOS_COMPACTOR_MEM_REQUEST) { $env:THANOS_COMPACTOR_MEM_REQUEST } else { "128Mi" }
$ThanosCMemLim       = if ($env:THANOS_COMPACTOR_MEM_LIMIT) { $env:THANOS_COMPACTOR_MEM_LIMIT } else { "256Mi" }

if ($WithMonitoring) {
    Write-Phase "PHASE 10 : OBSERVABILITY STACK (Prometheus + Thanos + Grafana)"

    if (-not (Assert-KubeApiHealthy)) {
        Write-Log "[ERROR] Kubernetes API server tidak merespons sebelum Phase 9." -ForegroundColor Red
        exit 1
    }

    kubectl create namespace $MonNs --dry-run=client -o yaml | kubectl apply -f - | Out-Null

    $MonitoringManifestsDir = Join-Path $ProjectRoot "k8s\monitoring"
    if (-not (Test-Path $MonitoringManifestsDir)) {
        New-Item -ItemType Directory -Path $MonitoringManifestsDir -Force | Out-Null
    }

    $ObjstoreSecretPath = Join-Path $MonitoringManifestsDir "thanos-objstore-secret.yaml"
    $ObjstoreSecretContent = @"
apiVersion: v1
kind: Secret
metadata:
  name: thanos-objstore-config
  namespace: $MonNs
type: Opaque
stringData:
  objstore.yml: |
    type: S3
    config:
      bucket: "$MonMinioBucket"
      endpoint: "$MonMinioEndpoint"
      access_key: "$MonMinioUser"
      secret_key: "$MonMinioPass"
      insecure: true
"@
    Set-Content -Path $ObjstoreSecretPath -Value $ObjstoreSecretContent -Encoding UTF8

    $PromValuesPath = Join-Path $MonitoringManifestsDir "prom-values.yaml"
    $PromValuesContent = @"
nodeExporter:
  enabled: false

grafana:
  adminPassword: "$GrafanaPass"

prometheus:
  prometheusSpec:
    replicas: $PromReplicas
    retention: $PromRetention
    replicaExternalLabelName: "replica"
    prometheusExternalLabelName: "cluster"
    externalLabels:
      cluster: "$KubeContext"
    serviceMonitorNamespaceSelector: {}
    resources:
      requests:
        cpu: "$PromCpuReq"
        memory: "$PromMemReq"
      limits:
        cpu: "$PromCpuLim"
        memory: "$PromMemLim"
    thanos:
      objectStorageConfig:
        existingSecret:
          name: thanos-objstore-config
          key: objstore.yml
  thanosService:
    enabled: true
  thanosServiceMonitor:
    enabled: true
"@
    Set-Content -Path $PromValuesPath -Value $PromValuesContent -Encoding UTF8

    $ThanosValuesPath = Join-Path $MonitoringManifestsDir "thanos-values.yaml"
    $ThanosValuesContent = @"
global:
  security:
    allowInsecureImages: true

image:
  registry: $ThanosRegistry
  repository: $ThanosRepo
  tag: $ThanosTag

existingObjstoreSecret: "thanos-objstore-config"

query:
  enabled: true
  dnsDiscovery:
    enabled: true
    sidecarsService: "$MonReleaseProm-kube-prometheus-thanos-discovery"
    sidecarsNamespace: "$MonNs"
  resources:
    requests:
      memory: "$ThanosQMemReq"
    limits:
      memory: "$ThanosQMemLim"

queryFrontend:
  enabled: false

storegateway:
  enabled: true
  persistence:
    enabled: $ThanosStorePersist
  resources:
    requests:
      memory: "$ThanosSMemReq"
    limits:
      memory: "$ThanosSMemLim"

compactor:
  enabled: true
  retentionResolutionRaw: 30d
  retentionResolution5m: 90d
  retentionResolution1h: 1y
  persistence:
    enabled: $ThanosCompPersist
  resources:
    requests:
      memory: "$ThanosCMemReq"
    limits:
      memory: "$ThanosCMemLim"
"@
    Set-Content -Path $ThanosValuesPath -Value $ThanosValuesContent -Encoding UTF8

    $IngressPath = Join-Path $MonitoringManifestsDir "monitoring-ingress.yaml"
    $IngressContent = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: monitoring-ingress
  namespace: $MonNs
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: "50m"
spec:
  ingressClassName: nginx
  rules:
    - host: $HostThanos
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $MonReleaseThanos-query
                port:
                  number: 9090
    - host: $HostGrafana
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $MonReleaseProm-grafana
                port:
                  number: 80
"@
    Set-Content -Path $IngressPath -Value $IngressContent -Encoding UTF8
    Write-Log "[OK] Monitoring YAML manifests generated in $MonitoringManifestsDir." -ForegroundColor Green

    kubectl apply -f $ObjstoreSecretPath | Out-Null

    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update | Out-Null
    helm repo add bitnami https://charts.bitnami.com/bitnami --force-update | Out-Null
    helm repo update | Out-Null

    if (-not (Assert-KubeApiHealthy)) {
        Write-Log "[ERROR] Kubernetes API server tidak merespons sebelum deploy kube-prom." -ForegroundColor Red
        exit 1
    }

    # Auto-clean CRD monitoring.coreos.com yang tersangkut Terminating
    $patchFile = "$env:TEMP\crd-finalizer-patch.json"
    '{"metadata":{"finalizers":[]}}' | Set-Content -Path $patchFile -Encoding ascii

    $crdNames = kubectl get crd -o name --request-timeout=10s 2>$null | Where-Object { $_ -match "monitoring\.coreos\.com" }
    $cleanedAny = $false
    foreach ($crd in $crdNames) {
        $c = $crd -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
        $delTs = kubectl get crd $c -o jsonpath="{.metadata.deletionTimestamp}" --request-timeout=10s 2>$null
        if (-not [string]::IsNullOrWhiteSpace($delTs)) {
            $cleanedAny = $true
            Write-Log "[FIX] CRD '$c' tersangkut Terminating, melepas finalizer..." -ForegroundColor Yellow
            $null = cmd /c "kubectl patch crd $c --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
            $null = cmd /c "kubectl delete crd $c --force --grace-period=0 --wait=false --ignore-not-found=true --request-timeout=10s 2>nul"
        }
    }
    Remove-Item $patchFile -ErrorAction SilentlyContinue

    if ($cleanedAny) {
        Write-Log "Menunggu CRD Terminating benar-benar hilang..." -ForegroundColor DarkGray
        for ($w = 1; $w -le 15; $w++) {
            $stillStuck = kubectl get crd -o name --request-timeout=5s 2>$null | Where-Object {
                $name = $_ -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
                $name -match "monitoring\.coreos\.com" -and (kubectl get crd $name -o jsonpath="{.metadata.deletionTimestamp}" --request-timeout=5s 2>$null)
            }
            if (-not $stillStuck) { break }
            Start-Sleep -Seconds 1
        }
    }

    Write-Log "Deploying Kube-Prometheus Stack..." -ForegroundColor Cyan
    helm upgrade --install $MonReleaseProm prometheus-community/kube-prometheus-stack `
        --namespace $MonNs `
        -f $PromValuesPath `
        --wait --timeout 10m --skip-schema-validation
    if ($LASTEXITCODE -ne 0) {
        Write-Log "[ERROR] Deploy $MonReleaseProm gagal atau timeout. Periksa pod di namespace $MonNs." -ForegroundColor Red
        exit 1
    }

    if (-not (Assert-KubeApiHealthy)) {
        Write-Log "[ERROR] Kubernetes API server tidak merespons sebelum deploy Thanos." -ForegroundColor Red
        exit 1
    }

    Write-Log "Deploying Thanos ($ThanosRegistry/$ThanosRepo`:$ThanosTag)..." -ForegroundColor Cyan
    helm upgrade --install $MonReleaseThanos bitnami/thanos `
        --namespace $MonNs `
        -f $ThanosValuesPath `
        --wait --timeout 15m
    if ($LASTEXITCODE -ne 0) {
        Write-Log "[ERROR] Deploy $MonReleaseThanos gagal atau timeout." -ForegroundColor Red
        exit 1
    }

    kubectl delete pod -l app.kubernetes.io/component=storegateway -n $MonNs --ignore-not-found | Out-Null
    kubectl apply -f $IngressPath | Out-Null

    Write-Log "[OK] Observability stack deployed in namespace '$MonNs'." -ForegroundColor Green
} else {
    Write-Log "[SKIP] Skipping Observability Stack (gunakan -WithMonitoring untuk mengaktifkan)." -ForegroundColor Yellow
}

# ==============================================================================
# PHASE 11 : WINDOWS HOSTS CONFIGURATION & FINAL SUMMARY
# ==============================================================================
Write-Phase "PHASE 11 : WINDOWS HOSTS CONFIGURATION & ACCESS SUMMARY"

$HostsFile    = "C:\Windows\System32\drivers\etc\hosts"
$LocalDomains = @($HostArgoCD, $HostPgAdmin, $HostAppDev)
if (-not $AiOnly) {
    $LocalDomains += @($HostJenkins, $HostNexus, $HostSonarQube, $HostVault, $HostAppStaging, $HostAppProd)
}
if ($WithMonitoring) {
    $LocalDomains += @($HostThanos, $HostGrafana, $HostMinio)
}

$HostsContent   = Get-Content $HostsFile -Raw
$MissingDomains = $LocalDomains | Where-Object { $HostsContent -notmatch [regex]::Escape($_) }

if ($MissingDomains.Count -gt 0) {
    $NewEntry = "127.0.0.1 $($MissingDomains -join ' ')"
    try {
        Add-Content -Path $HostsFile -Value "`n$NewEntry" -ErrorAction Stop
        ipconfig /flushdns | Out-Null
        Write-Log "[OK] Added '$NewEntry' to Windows hosts file." -ForegroundColor Green
    } catch {
        Write-Log "[WARN] Failed to update $HostsFile (requires Administrator)." -ForegroundColor Yellow
    }
} else {
    Write-Log "[OK] All local domains are already configured in Windows hosts file." -ForegroundColor Green
}

Write-Host "`n==================================================================" -ForegroundColor Green
Write-Host " [OK] DONE! ALL SELECTED COMPONENTS INSTALLED!" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Green
Write-Log " - Ollama (Host)   : http://host.docker.internal:11434 (Container: ollama-llm)"
Write-Log " - Argo CD         : http://$HostArgoCD (User: admin, Pass: $ArgoPass | NS: argocd)" -ForegroundColor Green
Write-Log " - PGAdmin         : http://$HostPgAdmin (User: $PgAdminEmail, Pass: $PgAdminPass | NS: $MonNs)"
Write-Log " - App (Dev)       : http://$HostAppDev"
if (-not $AiOnly) {
    Write-Log " - Jenkins         : http://$HostJenkins (atau http://localhost:8080)"
    Write-Log "   Credentials     : $jenkinsInitPass" -ForegroundColor Green
    Write-Log " - Nexus 3         : http://$HostNexus (User: admin, Pass: $NexusPass)" -ForegroundColor Green
    Write-Log " - SonarQube       : http://$HostSonarQube (User: admin, Pass: $SonarPass)" -ForegroundColor Green
    Write-Log " - HashiCorp Vault : http://$HostVault (Token: $vaultRootToken | NS: $MinioNs)" -ForegroundColor Green
    Write-Log " - PostgreSQL      : localhost:5432 (User: postgres, Pass: $PgPass)"
    Write-Log " - App (Stg/Prod)  : http://$HostAppStaging | http://$HostAppProd"
}
if ($WithMonitoring) {
    Write-Log " - Thanos Query UI : http://$HostThanos" -ForegroundColor Cyan
    Write-Log " - Grafana UI      : http://$HostGrafana (User: admin | Pass: $GrafanaPass)" -ForegroundColor Cyan
    Write-Log " - MinIO (S3)      : http://$HostMinio (User: $MonMinioUser | Pass: $MonMinioPass | NS: $MinioNs)" -ForegroundColor Cyan
    Write-Log " - Grafana Prom DS : http://$MonReleaseThanos-query.$MonNs.svc.cluster.local:9090" -ForegroundColor DarkCyan
}
Write-Host "==================================================================" -ForegroundColor Green
