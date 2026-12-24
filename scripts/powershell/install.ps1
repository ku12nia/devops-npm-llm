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

# --- HELPER FUNCTIONS ---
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

function Render-YamlTemplate {
    param (
        [Parameter(Mandatory=$true)][string]$TemplatePath,
        [hashtable]$Tokens = @{},
        [string]$OutFile = ""
    )
    if (-not (Test-Path $TemplatePath)) {
        Write-Log "[ERROR] Template tidak ditemukan: $TemplatePath" -ForegroundColor Red
        exit 1
    }
    $content = Get-Content $TemplatePath -Raw
    foreach ($key in $Tokens.Keys) {
        $content = $content.Replace($key, [string]$Tokens[$key])
    }
    if ($OutFile) {
        Set-Content -Path $OutFile -Value $content -Encoding UTF8
    } else {
        return $content
    }
}

function Apply-SimpleIngress {
    param (
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][string]$Namespace,
        [Parameter(Mandatory=$true)][string]$HostName,
        [Parameter(Mandatory=$true)][string]$ServiceName,
        [Parameter(Mandatory=$true)][int]$Port,
        [string[]]$Annotations = @()
    )
    $annoBlock = ""
    if ($Annotations.Count -gt 0) {
        $lines = $Annotations | ForEach-Object { "    $_" }
        $annoBlock = "  annotations:`n" + ($lines -join "`n") + "`n"
    }
    $ingressYaml = @"
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: $Name
  namespace: $Namespace
$annoBlock
spec:
  ingressClassName: nginx
  rules:
    - host: $HostName
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $ServiceName
                port:
                  number: $Port
"@
    $ingressYaml | kubectl apply -f - | Out-Null
}

function Clear-StuckMonitoringCrds {
    $crdNames = kubectl get crd -o name --request-timeout=10s 2>$null | Where-Object { $_ -match "monitoring\.coreos\.com" }
    if (-not $crdNames) { return }

    $patchFile = "$env:TEMP\crd-finalizer-patch.json"
    '{"metadata":{"finalizers":[]}}' | Set-Content -Path $patchFile -Encoding ascii

    $cleanedAny = $false
    foreach ($crd in $crdNames) {
        $c = $crd -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
        $delTs = kubectl get crd $c -o jsonpath="{.metadata.deletionTimestamp}" --request-timeout=10s 2>$null
        if (-not [string]::IsNullOrWhiteSpace($delTs)) {
            $cleanedAny = $true
            Write-Log "[FIX] CRD '$c' stuck in 'Terminating' state, removing finalizer..." -ForegroundColor Yellow
            $null = cmd /c "kubectl patch crd $c --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
            $null = cmd /c "kubectl delete crd $c --force --grace-period=0 --wait=false --ignore-not-found=true --request-timeout=10s 2>nul"
        }
    }
    Remove-Item $patchFile -ErrorAction SilentlyContinue

    if ($cleanedAny) {
        Write-Log "Waiting for the CRD Terminating state to completely disappear." -ForegroundColor DarkGray
        for ($w = 1; $w -le 15; $w++) {
            $stillStuck = kubectl get crd -o name --request-timeout=5s 2>$null | Where-Object {
                $name = $_ -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
                $name -match "monitoring\.coreos\.com" -and (kubectl get crd $name -o jsonpath="{.metadata.deletionTimestamp}" --request-timeout=5s 2>$null)
            }
            if (-not $stillStuck) { break }
            Start-Sleep -Seconds 1
        }
    }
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

foreach ($tool in @("docker", "kubectl", "helm")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Write-Log "[ERROR] Tool '$tool' not found in PATH." -ForegroundColor Red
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
New-Item -ItemType Directory -Path $binFolderPath -Force | Out-Null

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
# PHASE 2 : HOST OLLAMA (Docker Desktop - Auto-Detect GPU / VRAM / CPU Fallback)
# ==============================================================================
Write-Phase "PHASE 2 : HOST OLLAMA (Docker Desktop)"

$gpuMode   = "cpu"
$gpuName   = "None"
$gpuVramMb = 0

if (Get-Command nvidia-smi -ErrorAction SilentlyContinue) {
    $smiOut = nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null | Select-Object -First 1
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($smiOut)) {
        $parts = $smiOut -split ","
        $gpuName   = $parts[0].Trim()
        $gpuVramMb = [int]($parts[1].Trim())
        $gpuMode   = if ($gpuVramMb -le 6500) { "gpu-low-vram" } else { "gpu-high-vram" }
    }
}

Write-Log "Hardware profile detected: $gpuMode (GPU: $gpuName | VRAM: ${gpuVramMb}MB)" -ForegroundColor Cyan

$ollamaArgs = @(
    "-d",
    "--restart", "unless-stopped",
    "--name", "ollama-llm",
    "-p", "11434:11434",
    "-v", "ollama_models:/root/.ollama"
)

if ($gpuMode -eq "gpu-low-vram") {
    $ollamaArgs += @(
        "--gpus", "device=0",
        "-e", "NVIDIA_VISIBLE_DEVICES=all",
        "-e", "NVIDIA_DRIVER_CAPABILITIES=compute,utility",
        "-e", "OLLAMA_FLASH_ATTENTION=1",
        "-e", "OLLAMA_KV_CACHE_TYPE=q8_0",
        "-e", "OLLAMA_MAX_LOADED_MODELS=1",
        "-e", "OLLAMA_NUM_PARALLEL=1"
    )
    $expectedEnv = "OLLAMA_KV_CACHE_TYPE=q8_0"
} elseif ($gpuMode -eq "gpu-high-vram") {
    $ollamaArgs += @(
        "--gpus", "device=0",
        "-e", "NVIDIA_VISIBLE_DEVICES=all",
        "-e", "NVIDIA_DRIVER_CAPABILITIES=compute,utility",
        "-e", "OLLAMA_FLASH_ATTENTION=1"
    )
    $expectedEnv = "OLLAMA_FLASH_ATTENTION=1"
} else {
    $ollamaArgs += @(
        "-e", "OLLAMA_MAX_LOADED_MODELS=1",
        "-e", "OLLAMA_NUM_PARALLEL=1"
    )
    $expectedEnv = "OLLAMA_MODE=cpu"
    $ollamaArgs += @("-e", $expectedEnv)
}

$ollamaArgs += "ollama/ollama:latest"

$ollamaExists  = docker ps -a --filter "name=^/ollama-llm$" --format "{{.Names}}"
$needsRecreate = $false

if ($ollamaExists) {
    $envCheck = docker inspect ollama-llm --format "{{range .Config.Env}}{{println .}}{{end}}" 2>$null
    if ($envCheck -notmatch [regex]::Escape($expectedEnv)) {
        Write-Log "Profil container ollama-llm berubah (target: $gpuMode). Recreate..." -ForegroundColor Yellow
        docker rm -f ollama-llm | Out-Null
        $needsRecreate = $true
    }
}

if (-not $ollamaExists -or $needsRecreate) {
    Write-Log "Creating an ollama-llm container with the '$gpuMode' profile..." -ForegroundColor Cyan
    docker @("run") @ollamaArgs | Out-Null
} else {
    $ollamaRunning = docker ps --filter "name=^/ollama-llm$" --format "{{.Names}}"
    if (-not $ollamaRunning) {
        Write-Log "Restarting the ollama-llm container." -ForegroundColor Yellow
        docker start ollama-llm | Out-Null
    }
}

Start-Sleep -Seconds 2
if ($gpuMode -ne "cpu") {
    $gpuCheck = docker exec ollama-llm nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2>$null
    if ($gpuCheck) {
        Write-Log "[OK] ollama-llm is ready at http://host.docker.internal:11434 | Mode: $gpuMode | GPU: $gpuCheck" -ForegroundColor Green
    } else {
        Write-Log "[WARN] ollama-llm is running ($gpuMode), but nvidia-smi inside the container has not responded." -ForegroundColor Yellow
    }
} else {
    Write-Log "[OK] ollama-llm siap di http://host.docker.internal:11434 | Mode: CPU-only" -ForegroundColor Green
}


# ==============================================================================
# PHASE 3 : NEXUS REPOSITORY & BINARY UPLOADS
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
} else {
    Write-Log "[SKIP] Skipping Nexus setup (-AiOnly active)." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 4 : KUBERNETES VALIDATION, HELM REPOS, INGRESS-NGINX, BRIDGE & METRICS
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

Write-Log "Updating Helm repositories..." -ForegroundColor Cyan
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx --force-update | Out-Null
helm repo add argo https://argoproj.github.io/argo-helm --force-update | Out-Null
helm repo add runix https://helm.runix.net --force-update | Out-Null
if (-not $AiOnly) {
    helm repo add hashicorp https://helm.releases.hashicorp.com --force-update | Out-Null
}
if ($WithMonitoring) {
    helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update | Out-Null
    helm repo add bitnami https://charts.bitnami.com/bitnami --force-update | Out-Null
}
helm repo update | Out-Null

$null = cmd /c "kubectl delete validatingwebhookconfiguration ingress-nginx-admission --ignore-not-found=true 2>nul"

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx `
    --namespace ingress-nginx `
    --create-namespace `
    --set controller.service.type=LoadBalancer `
    --wait --timeout 5m
Write-Log "[OK] Ingress-Nginx Controller ready in namespace 'ingress-nginx'." -ForegroundColor Green

if (-not $AiOnly) {
    $DockerHostIp = (Resolve-DnsName -Name "host.docker.internal" -Type A -ErrorAction SilentlyContinue | Select-Object -First 1).IPAddress
    if ([string]::IsNullOrWhiteSpace($DockerHostIp)) { $DockerHostIp = "192.168.65.254" }

    $composeServices = @(
        @{ Name = "ext-jenkins";   Host = $HostJenkins;   Port = 8080 },
        @{ Name = "ext-nexus";     Host = $HostNexus;     Port = 8082 },
        @{ Name = "ext-sonarqube"; Host = $HostSonarQube; Port = 9002 }
    )

    $yamlParts    = @()
    $ingressRules = @()
    foreach ($svc in $composeServices) {
        $yamlParts += @"
apiVersion: v1
kind: Service
metadata:
  name: $($svc.Name)
  namespace: ingress-nginx
spec:
  ports:
    - name: http
      port: $($svc.Port)
      targetPort: $($svc.Port)
---
apiVersion: v1
kind: Endpoints
metadata:
  name: $($svc.Name)
  namespace: ingress-nginx
subsets:
  - addresses:
      - ip: $DockerHostIp
    ports:
      - name: http
        port: $($svc.Port)
---
"@
        $ingressRules += @"
    - host: $($svc.Host)
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: $($svc.Name)
                port:
                  number: $($svc.Port)
"@
    }

    $ComposeIngressDir = Join-Path $ProjectRoot "k8s\ingress"
    New-Item -ItemType Directory -Path $ComposeIngressDir -Force | Out-Null
    $ComposeBridgePath = Join-Path $ComposeIngressDir "docker-compose-ingress.yaml"

    $finalYaml = ($yamlParts -join "`n") + @"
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
$($ingressRules -join "`n")
"@
    Set-Content -Path $ComposeBridgePath -Value $finalYaml -Encoding UTF8
    kubectl apply -f $ComposeBridgePath | Out-Null
    Write-Log "[OK] Docker Compose Ingress applied ($HostJenkins, $HostNexus, $HostSonarQube -> $DockerHostIp)." -ForegroundColor Green
}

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

kubectl rollout status deployment/metrics-server -n kube-system --timeout=120s | Out-Null
Write-Log "[OK] Metrics-Server ready in namespace 'kube-system'." -ForegroundColor Green


# ==============================================================================
# PHASE 5 : ARGO CD SETUP + INGRESS
# ==============================================================================
Write-Phase "PHASE 5 : ARGO CD SETUP & INGRESS"

$ArgoValuesPath = Join-Path $ProjectRoot "k8s\argocd\argocd-values.yaml"
if (-not (Test-Path $ArgoValuesPath)) {
    Write-Log "[ERROR] File tidak ditemukan: $ArgoValuesPath" -ForegroundColor Red
    exit 1
}

$null = cmd /c "helm status argocd -n argocd 2>nul"
if ($LASTEXITCODE -ne 0) {
    $null = cmd /c "kubectl delete deploy,sts,svc,cm -l app.kubernetes.io/part-of=argocd -n argocd --ignore-not-found=true 2>nul"
}

Write-Log "Deploying Argo CD via Helm into namespace 'argocd'..." -ForegroundColor Cyan
helm upgrade --install argocd argo/argo-cd `
    --namespace argocd `
    --create-namespace `
    -f $ArgoValuesPath `
    --wait --timeout 10m

$bcryptOutput = kubectl exec -n argocd deploy/argocd-server -- argocd account bcrypt --password $ArgoPass
$bcryptHash   = ($bcryptOutput | Select-Object -Last 1).Trim()
$encodedHash  = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($bcryptHash))
$encodedMtime = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")))
$patchFile    = Join-Path $ProjectRoot "argo-patch.json"
"{ `"data`": { `"admin.password`": `"$encodedHash`", `"admin.passwordMtime`": `"$encodedMtime`" } }" | Out-File -FilePath $patchFile -Encoding ascii
kubectl patch secret argocd-secret -n argocd --type='merge' --patch-file $patchFile | Out-Null
Remove-Item $patchFile -ErrorAction SilentlyContinue
$null = cmd /c "kubectl delete secret argocd-initial-admin-secret -n argocd --ignore-not-found=true 2>nul"
$null = cmd /c "kubectl delete application argocd -n argocd --ignore-not-found=true 2>nul"

Apply-SimpleIngress -Name "argocd-ingress" -Namespace "argocd" -HostName $HostArgoCD -ServiceName "argocd-server" -Port 80 `
    -Annotations @('nginx.ingress.kubernetes.io/backend-protocol: "HTTP"')

kubectl rollout restart deploy/argocd-server -n argocd | Out-Null
kubectl rollout status deploy/argocd-server -n argocd --timeout=120s

$AppManifest = Join-Path $ProjectRoot "k8s\argocd\application.yaml"
if (Test-Path $AppManifest) {
    Write-Log "Registering ArgoCD Applications from $AppManifest." -ForegroundColor Cyan
    kubectl apply -f $AppManifest | Out-Null
    Write-Log "[OK] ArgoCD Applications registered (auto-sync enabled)." -ForegroundColor Green
} else {
    Write-Log "[WARN] Manifest not found at $AppManifest; skipping application registration." -ForegroundColor Yellow
}


# ==============================================================================
# PHASE 6 : PGADMIN SETUP IN MONITORING NAMESPACE ($MonNs)
# ==============================================================================
Write-Phase "PHASE 6 : PGADMIN SETUP IN NAMESPACE '$MonNs'"

$PgServersJsonPath = Join-Path $ProjectRoot "config\postgres17-connect.json"
if (-not (Test-Path $PgServersJsonPath)) {
    $PgServersJsonPath = Join-Path $ProjectRoot "postgres17-connect.json"
}

$PgServersArgs = @()
if (Test-Path $PgServersJsonPath) {
    $PgServersJsonHelmPath = $PgServersJsonPath -replace '\\', '/'
    Write-Log "Loading PostgreSQL server config from $PgServersJsonPath." -ForegroundColor Cyan
    $PgServersArgs = @("--set-file", "serverDefinitions.servers\.json=$PgServersJsonHelmPath")
} else {
    Write-Log "[WARN] postgres17-connect.json not found; PGAdmin installed without server presets." -ForegroundColor Yellow
}

helm upgrade --install pgadmin runix/pgadmin4 -n $MonNs `
    --set env.email="$PgAdminEmail" `
    --set env.password="$PgAdminPass" `
    --set service.type=LoadBalancer `
    --set service.port=8081 `
    @PgServersArgs `
    --wait --timeout 180s | Out-Null

Apply-SimpleIngress -Name "pgadmin-ingress" -Namespace $MonNs -HostName $HostPgAdmin -ServiceName "pgadmin-pgadmin4" -Port 8081
Write-Log "[OK] PGAdmin ready at http://$HostPgAdmin (NS: $MonNs)." -ForegroundColor Green


# ==============================================================================
# PHASE 7 : HASHICORP VAULT IN '$MinioNs' (Idempotent Deploy, Auto-Unseal & Sync)
# ==============================================================================
$vaultRootToken = "Skipped (-AiOnly active)"
if (-not $AiOnly) {
    Write-Phase "PHASE 7 : HASHICORP VAULT (NAMESPACE: $MinioNs)"

    $keyFile = Join-Path $ProjectRoot "vault-keys.json"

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
    $vaultStatus = ((cmd /c "kubectl exec -n $MinioNs vault-0 -- vault status -format=json 2>nul") -join "`n") | ConvertFrom-Json

    if (-not $vaultStatus.initialized) {
        kubectl exec -n $MinioNs vault-0 -- vault operator init -key-shares=1 -key-threshold=1 -format=json | Out-File -FilePath $keyFile -Encoding utf8
    } elseif (-not (Test-Path $keyFile) -and (-not [string]::IsNullOrWhiteSpace($env:VAULT_BACKUP_JSON))) {
        $env:VAULT_BACKUP_JSON | Out-File -FilePath $keyFile -Encoding utf8
    }

    $vaultKeys      = Get-Content $keyFile | ConvertFrom-Json
    $unsealKey      = $vaultKeys.unseal_keys_b64[0]
    $vaultRootToken = $vaultKeys.root_token

    $vaultStatus = ((cmd /c "kubectl exec -n $MinioNs vault-0 -- vault status -format=json 2>nul") -join "`n") | ConvertFrom-Json
    if ($vaultStatus.sealed) {
        kubectl exec -n $MinioNs vault-0 -- vault operator unseal $unsealKey | Out-Null
    }

    kubectl exec -n $MinioNs vault-0 -- vault login $vaultRootToken | Out-Null
    $secretsList = ((cmd /c "kubectl exec -n $MinioNs vault-0 -- vault secrets list -format=json 2>nul") -join "`n") | ConvertFrom-Json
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
            if (-not [string]::IsNullOrEmpty($pairs[$k])) {
                $kvArgs += "$k=$($pairs[$k])"
                $hasValues = $true
            }
        }
        if ($hasValues) {
            kubectl exec -n $MinioNs vault-0 -- vault @kvArgs | Out-Null
        }
    }

    Apply-SimpleIngress -Name "vault-ingress" -Namespace $MinioNs -HostName $HostVault -ServiceName "vault" -Port 8200 `
        -Annotations @('nginx.ingress.kubernetes.io/backend-protocol: "HTTP"')
    Write-Log "[OK] Vault ready at http://$HostVault (NS: $MinioNs) and credentials synced." -ForegroundColor Green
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
            if ($response.status -eq "UP") { $isUp = $true; break }
        } catch {
            Start-Sleep -Seconds 5
        }
    }
    if (-not $isUp) { Write-Log "[ERROR] SonarQube failed to respond in time." -ForegroundColor Red; exit 1 }

    $base64AuthInfo = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(("{0}:{1}" -f $username, $SonarPass)))
    $headers        = @{ Authorization = "Basic $base64AuthInfo" }
    try {
        Invoke-RestMethod -Uri "$sonarUrl/api/authentication/validate" -Method Get -Headers $headers -ErrorAction Stop | Out-Null
    } catch {
        $defaultBase64  = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes(("{0}:admin" -f $username)))
        $defaultHeaders = @{ Authorization = "Basic $defaultBase64" }
        $body           = @{ login = "admin"; previousPassword = "admin"; password = $SonarPass }
        Invoke-RestMethod -Uri "$sonarUrl/api/users/change_password" -Method Post -Headers $defaultHeaders -Body $body -ContentType "application/x-www-form-urlencoded" -ErrorAction Stop | Out-Null
    }

    $projectKey  = "node-app-backend"
    $encodedName = [uri]::EscapeDataString("Node JS Backend App")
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
$MonReleaseMinio  = if ($env:RELEASE_MINIO) { $env:RELEASE_MINIO } else { "minio" }
$MonMinioEndpoint = if ($env:MINIO_ENDPOINT) { $env:MINIO_ENDPOINT } else { "$MonReleaseMinio.$MinioNs.svc.cluster.local:9000" }
$MonMinioImg      = if ($env:MINIO_IMAGE) { $env:MINIO_IMAGE } else { "pgsty/minio:latest" }
$MonMinioCliImg   = if ($env:MINIO_CLI_IMAGE) { $env:MINIO_CLI_IMAGE } else { "amazon/aws-cli:latest" }
$MonMinioMemReq   = if ($env:MINIO_MEM_REQUEST) { $env:MINIO_MEM_REQUEST } else { "256Mi" }
$MonMinioMemLim   = if ($env:MINIO_MEM_LIMIT) { $env:MINIO_MEM_LIMIT } else { "512Mi" }

Write-Phase "PHASE 9 : MINIO (S3 OBJECT STORAGE) (NAMESPACE: $MinioNs)"

$MinioManifestPath = Join-Path $ProjectRoot "k8s\minio\minio-stack.yaml"
kubectl delete job minio-create-bucket -n $MinioNs --ignore-not-found | Out-Null

$minioYaml = Render-YamlTemplate -TemplatePath $MinioManifestPath -Tokens @{
    "__MINIO_RELEASE__" = $MonReleaseMinio
    "__MINIO_NS__"      = $MinioNs
    "__MINIO_IMG__"     = $MonMinioImg
    "__MINIO_CLI_IMG__" = $MonMinioCliImg
    "__MINIO_USER__"    = $MonMinioUser
    "__MINIO_PASS__"    = $MonMinioPass
    "__HOST_MINIO__"    = $HostMinio
    "__MINIO_MEM_REQ__" = $MonMinioMemReq
    "__MINIO_MEM_LIM__" = $MonMinioMemLim
    "__MINIO_BUCKET__"  = $MonMinioBucket
}
$minioYaml | kubectl apply -f - | Out-Null

Apply-SimpleIngress -Name "minio-ingress" -Namespace $MinioNs -HostName $HostMinio -ServiceName $MonReleaseMinio -Port 9001 `
    -Annotations @(
        'nginx.ingress.kubernetes.io/proxy-body-size: "0"',
        'nginx.ingress.kubernetes.io/proxy-http-version: "1.1"',
        'nginx.ingress.kubernetes.io/proxy-read-timeout: "600"',
        'nginx.ingress.kubernetes.io/proxy-send-timeout: "600"'
    )

kubectl wait --for=condition=ready pod -l app=$MonReleaseMinio -n $MinioNs --timeout=240s
kubectl wait --for=condition=complete job/minio-create-bucket -n $MinioNs --timeout=240s
Write-Log "[OK] MinIO (S3) ready at http://$HostMinio (NS: $MinioNs)." -ForegroundColor Green


# ==============================================================================
# PHASE 10 : OBSERVABILITY STACK (Prometheus + Thanos + Grafana)
# ==============================================================================
$MonReleaseProm     = if ($env:RELEASE_PROM) { $env:RELEASE_PROM } else { "kube-prom" }
$PromReplicas       = if ($env:PROM_REPLICAS) { $env:PROM_REPLICAS } else { "1" }
$PromRetention      = if ($env:PROM_RETENTION) { $env:PROM_RETENTION } else { "6h" }
$PromCpuReq         = if ($env:PROM_CPU_REQUEST) { $env:PROM_CPU_REQUEST } else { "250m" }
$PromMemReq         = if ($env:PROM_MEM_REQUEST) { $env:PROM_MEM_REQUEST } else { "512Mi" }
$PromCpuLim         = if ($env:PROM_CPU_LIMIT) { $env:PROM_CPU_LIMIT } else { "500m" }
$PromMemLim         = if ($env:PROM_MEM_LIMIT) { $env:PROM_MEM_LIMIT } else { "1Gi" }

$MonReleaseThanos   = if ($env:RELEASE_THANOS) { $env:RELEASE_THANOS } else { "thanos" }
$ThanosRegistry     = if ($env:THANOS_IMAGE_REGISTRY) { $env:THANOS_IMAGE_REGISTRY } else { "quay.io" }
$ThanosRepo         = if ($env:THANOS_IMAGE_REPO) { $env:THANOS_IMAGE_REPO } else { "thanos/thanos" }
$ThanosTag          = if ($env:THANOS_IMAGE_TAG) { $env:THANOS_IMAGE_TAG } else { "v0.37.2" }
$ThanosStorePersist = if ($env:THANOS_STORE_PERSISTENCE) { $env:THANOS_STORE_PERSISTENCE } else { "false" }
$ThanosCompPersist  = if ($env:THANOS_COMPACTOR_PERSISTENCE) { $env:THANOS_COMPACTOR_PERSISTENCE } else { "false" }
$ThanosQMemReq      = if ($env:THANOS_QUERY_MEM_REQUEST) { $env:THANOS_QUERY_MEM_REQUEST } else { "128Mi" }
$ThanosQMemLim      = if ($env:THANOS_QUERY_MEM_LIMIT) { $env:THANOS_QUERY_MEM_LIMIT } else { "256Mi" }
$ThanosSMemReq      = if ($env:THANOS_STORE_MEM_REQUEST) { $env:THANOS_STORE_MEM_REQUEST } else { "512Mi" }
$ThanosSMemLim      = if ($env:THANOS_STORE_MEM_LIMIT) { $env:THANOS_STORE_MEM_LIMIT } else { "1Gi" }
$ThanosCMemReq      = if ($env:THANOS_COMPACTOR_MEM_REQUEST) { $env:THANOS_COMPACTOR_MEM_REQUEST } else { "128Mi" }
$ThanosCMemLim      = if ($env:THANOS_COMPACTOR_MEM_LIMIT) { $env:THANOS_COMPACTOR_MEM_LIMIT } else { "256Mi" }

if ($WithMonitoring) {
    Write-Phase "PHASE 10 : OBSERVABILITY STACK (Prometheus + Thanos + Grafana)"

    # 1. Thanos Objstore Secret
    $objstoreYaml = Render-YamlTemplate -TemplatePath (Join-Path $ProjectRoot "k8s\monitoring\thanos-objstore-secret.yaml") -Tokens @{
        "__MON_NS__"         = $MonNs
        "__MINIO_BUCKET__"   = $MonMinioBucket
        "__MINIO_ENDPOINT__" = $MonMinioEndpoint
        "__MINIO_USER__"     = $MonMinioUser
        "__MINIO_PASS__"     = $MonMinioPass
    }
    $objstoreYaml | kubectl apply -f - | Out-Null
    Clear-StuckMonitoringCrds

    # 2. Prometheus Values
    $PromValuesTemp = "$env:TEMP\prom-values-rendered.yaml"
    Render-YamlTemplate -TemplatePath (Join-Path $ProjectRoot "k8s\monitoring\prom-values.yaml") -OutFile $PromValuesTemp -Tokens @{
        "__GRAFANA_PASS__"   = $GrafanaPass
        "__PROM_REPLICAS__"  = $PromReplicas
        "__PROM_RETENTION__" = $PromRetention
        "__KUBE_CONTEXT__"   = $KubeContext
        "__PROM_CPU_REQ__"   = $PromCpuReq
        "__PROM_MEM_REQ__"   = $PromMemReq
        "__PROM_CPU_LIM__"   = $PromCpuLim
        "__PROM_MEM_LIM__"   = $PromMemLim
    }
    Write-Log "Deploying Kube-Prometheus Stack..." -ForegroundColor Cyan
    helm upgrade --install $MonReleaseProm prometheus-community/kube-prometheus-stack `
        --namespace $MonNs `
        -f $PromValuesTemp `
        --wait --timeout 10m --skip-schema-validation
    Remove-Item $PromValuesTemp -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -ne 0) {
        Write-Log "[ERROR] Deployment of $MonReleaseProm failed or timed out. Check the pods in the $MonNs namespace." -ForegroundColor Red
        exit 1
    }

    # 3. Thanos Values
    $ThanosValuesTemp = "$env:TEMP\thanos-values-rendered.yaml"
    Render-YamlTemplate -TemplatePath (Join-Path $ProjectRoot "k8s\monitoring\thanos-values.yaml") -OutFile $ThanosValuesTemp -Tokens @{
        "__THANOS_REGISTRY__"      = $ThanosRegistry
        "__THANOS_REPO__"          = $ThanosRepo
        "__THANOS_TAG__"           = $ThanosTag
        "__PROM_RELEASE__"         = $MonReleaseProm
        "__MON_NS__"               = $MonNs
        "__THANOS_Q_MEM_REQ__"     = $ThanosQMemReq
        "__THANOS_Q_MEM_LIM__"     = $ThanosQMemLim
        "__THANOS_STORE_PERSIST__" = $ThanosStorePersist
        "__THANOS_S_MEM_REQ__"     = $ThanosSMemReq
        "__THANOS_S_MEM_LIM__"     = $ThanosSMemLim
        "__THANOS_COMP_PERSIST__"  = $ThanosCompPersist
        "__THANOS_C_MEM_REQ__"     = $ThanosCMemReq
        "__THANOS_C_MEM_LIM__"     = $ThanosCMemLim
    }
    Write-Log "Deploying Thanos ($ThanosRegistry/$ThanosRepo`:$ThanosTag)..." -ForegroundColor Cyan
    helm upgrade --install $MonReleaseThanos bitnami/thanos `
        --namespace $MonNs `
        -f $ThanosValuesTemp `
        --wait --timeout 15m
    Remove-Item $ThanosValuesTemp -ErrorAction SilentlyContinue
    if ($LASTEXITCODE -ne 0) {
        Write-Log "[ERROR] Deployment of $MonReleaseThanos failed or timed out." -ForegroundColor Red
        exit 1
    }
    kubectl delete pod -l app.kubernetes.io/component=storegateway -n $MonNs --ignore-not-found | Out-Null

    # 4. Apply centralized Ingress (if present)
    $CentralIngressPath = Join-Path $ProjectRoot "k8s\ingress\nginx-ingress.yaml"
    if (Test-Path $CentralIngressPath) {
        kubectl apply -f $CentralIngressPath | Out-Null
    }

    Write-Log "[OK] Observability stack deployed in namespace '$MonNs'." -ForegroundColor Green
} else {
    Write-Log "[SKIP] Skipping Observability Stack (use -WithMonitoring to enable)." -ForegroundColor Yellow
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
Write-Log " - Ollama (Host)           : http://host.docker.internal:11434 (Container: ollama-llm)"
Write-Log " - Argo CD                 : http://$HostArgoCD (User: admin, Pass: $ArgoPass | NS: argocd)" -ForegroundColor Green
Write-Log " - PGAdmin                 : http://$HostPgAdmin (User: $PgAdminEmail, Pass: $PgAdminPass | NS: $MonNs)"
if (-not $AiOnly) {
    Write-Log " - Jenkins             : http://$HostJenkins (atau http://localhost:8080)"
    Write-Log "   Credentials         : $jenkinsInitPass" -ForegroundColor Green
    Write-Log " - Nexus 3             : http://$HostNexus (User: admin, Pass: $NexusPass)" -ForegroundColor Green
    Write-Log " - SonarQube           : http://$HostSonarQube (User: admin, Pass: $SonarPass)" -ForegroundColor Green
    Write-Log " - HashiCorp Vault     : http://$HostVault (Token: $vaultRootToken | NS: $MinioNs)" -ForegroundColor Green
    Write-Log " - PostgreSQL          : localhost:5432 (User: postgres, Pass: $PgPass)"
    Write-Log " - App (Dev/Stg/Prod)  : http://$HostAppDev | http://$HostAppStaging | http://$HostAppProd"
}
if ($WithMonitoring) {
    Write-Log " - Thanos Query UI     : http://$HostThanos" -ForegroundColor Cyan
    Write-Log " - Grafana UI          : http://$HostGrafana (User: admin | Pass: $GrafanaPass)" -ForegroundColor Cyan
    Write-Log " - MinIO (S3)          : http://$HostMinio (User: $MonMinioUser | Pass: $MonMinioPass | NS: $MinioNs)" -ForegroundColor Cyan
    Write-Log " - Grafana Prom DS     : http://$MonReleaseThanos-query.$MonNs.svc.cluster.local:9090" -ForegroundColor DarkCyan
}
Write-Host "==================================================================" -ForegroundColor Green
