# ==============================================================================
# DEVOPS, GITOPS, AI-INFRA & OBSERVABILITY LOCAL LAB UNINSTALLER (NON-BLOCKING & SAFE)
#
# Usage:
#   .\scripts\powershell\uninstall.ps1                  -> Full cleanup (K8s + Ollama + Docker Compose)
#   .\scripts\powershell\uninstall.ps1 -ScaleDown       -> Matikan semua pod, Ollama & Compose (data/PVC aman)
#   .\scripts\powershell\uninstall.ps1 -ScaleUp         -> Nyalakan kembali semua pod, Ollama & Compose
#   .\scripts\powershell\uninstall.ps1 -OnlyArgoSamples -> Hapus resource sample ArgoCD saja
# ==============================================================================
param (
    [switch]$ScaleDown,
    [switch]$ScaleUp,
    [switch]$OnlyArgoSamples
)

$ErrorActionPreference = "Continue"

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

function Invoke-HelmUninstallFast {
    param (
        [string]$ReleaseName,
        [string]$Namespace
    )
    if (-not (Get-Command helm -ErrorAction SilentlyContinue)) { return }
    if ([string]::IsNullOrWhiteSpace($ReleaseName)) { return }

    kubectl delete secret -n $Namespace -l "owner=helm,name=$ReleaseName" --ignore-not-found=true --force --grace-period=0 2>$null | Out-Null
    helm uninstall $ReleaseName -n $Namespace --ignore-not-found=true --no-hooks --wait=false 2>$null | Out-Null
}

function Remove-NamespaceForce {
    param([string]$NsName)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }
    $exists = kubectl get namespace $NsName -o name 2>$null
    if (-not $exists) { return }

    Write-Log "[DEL] Force-cleaning resources in namespace '$NsName'..." -ForegroundColor Yellow

    $pvcs = kubectl get pvc -n $NsName -o jsonpath='{.items[*].metadata.name}' 2>$null
    if ($pvcs) {
        foreach ($pvc in ($pvcs -split "\s+")) {
            if ($pvc) {
                kubectl patch pvc $pvc -n $NsName -p '{"metadata":{"finalizers":null}}' --type=merge 2>$null | Out-Null
            }
        }
    }

    kubectl delete pods,deploy,sts,ds,rs,svc,ing,cm,secret,job,cronjob,pvc --all -n $NsName --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete namespace $NsName --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
    Start-Sleep -Seconds 2

    $stillThere = kubectl get namespace $NsName -o name 2>$null
    if ($stillThere) {
        kubectl patch namespace $NsName -p '{"spec":{"finalizers":[]}}' --type=merge 2>$null | Out-Null
        kubectl patch namespace $NsName --type=json -p='[{"op":"remove","path":"/metadata/finalizers"}]' 2>$null | Out-Null
        kubectl delete namespace $NsName --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
    }
}

function Remove-ArgoSampleResources {
    param([bool]$RemoveArgoCore = $true)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }

    $appList = kubectl get applications.argoproj.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"`n"}{end}' 2>$null
    if ($appList) {
        foreach ($item in ($appList -split "`n")) {
            $trimmed = $item.Trim()
            if ($trimmed -and $trimmed.Contains("|")) {
                $parts = $trimmed -split "\|", 2
                $ns = $parts[0]
                $name = $parts[1]
                Write-Log "[DEL] Removing ArgoCD Application '$name' in '$ns'..." -ForegroundColor Yellow
                kubectl patch application $name -n $ns -p '{"metadata":{"finalizers":[]}}' --type=merge 2>$null | Out-Null
                kubectl delete application $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
            }
        }
    }

    kubectl delete applicationsets.argoproj.io --all -A --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null

    $projList = kubectl get appprojects.argoproj.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"`n"}{end}' 2>$null
    if ($projList) {
        foreach ($item in ($projList -split "`n")) {
            $trimmed = $item.Trim()
            if ($trimmed -and $trimmed.Contains("|")) {
                $parts = $trimmed -split "\|", 2
                $ns = $parts[0]
                $name = $parts[1]
                if (-not $RemoveArgoCore -and $name -eq "default") { continue }
                Write-Log "[DEL] Removing ArgoCD AppProject '$name' in '$ns'..." -ForegroundColor Yellow
                kubectl patch appproject $name -n $ns -p '{"metadata":{"finalizers":[]}}' --type=merge 2>$null | Out-Null
                kubectl delete appproject $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
            }
        }
    }

    $protectedNs = @("kube-system", "kube-public", "kube-node-lease", "ingress-nginx", "vault", "monitoring", $MinioNs, $AiInfraNs)
    $allNs = kubectl get ns -o jsonpath='{.items[*].metadata.name}' 2>$null
    if ($allNs) {
        foreach ($ns in ($allNs -split "\s+")) {
            if ($ns -and ($protectedNs -notcontains $ns)) {
                kubectl delete all,cm,secret,ingress,pvc -l "app.kubernetes.io/instance" -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
                kubectl delete all,cm,secret,ingress,pvc -l "argocd.argoproj.io/instance" -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false 2>$null | Out-Null
            }
        }
    }

    foreach ($sampleNs in @("dev-apps", "staging-apps", "prod-apps", "sample-app", "npm-app", "demo-apps")) {
        Remove-NamespaceForce -NsName $sampleNs
    }
}

$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $ProjectRoot
$EnvFile = Join-Path $ProjectRoot ".env"

# ==============================================================================
# PHASE 0: LOAD .ENV CONFIGURATION
# ==============================================================================
Write-Phase "PHASE 0: LOAD .ENV CONFIGURATION"
if (Test-Path $EnvFile) {
    Get-Content $EnvFile | ForEach-Object {
        $line = $_.Trim()
        if ($line -and -not $line.StartsWith("#") -and ($line -match '^[A-Za-z_][A-Za-z0-9_]*=(.*)$')) {
            $parts = $line -split "=", 2
            if ($parts.Length -eq 2) {
                $cleanVal = $parts[1].Trim().Trim('"').Trim("'")
                [Environment]::SetEnvironmentVariable($parts[0].Trim(), $cleanVal, "Process")
            }
        }
    }
    Write-Log "[OK] Loaded .env from $EnvFile" -ForegroundColor Green
} else {
    Write-Log "[WARN] .env not found at $EnvFile, using fallback defaults." -ForegroundColor Yellow
}

$KubeContext    = if ($env:KUBE_CONTEXT) { $env:KUBE_CONTEXT } else { "docker-desktop" }
$MonNs          = if ($env:NAMESPACE) { $env:NAMESPACE } else { "monitoring" }
$MinioNs        = if ($env:MINIO_NAMESPACE) { $env:MINIO_NAMESPACE } else { "devops" }
$AiInfraNs      = "ai-infra"
$MonReleaseMin  = if ($env:RELEASE_MINIO) { $env:RELEASE_MINIO } else { "minio" }
$MonReleaseProm = if ($env:RELEASE_PROM) { $env:RELEASE_PROM } else { "kube-prom" }
$MonReleaseTha  = if ($env:RELEASE_THANOS) { $env:RELEASE_THANOS } else { "thanos" }
$PromReplicas   = if ($env:PROM_REPLICAS) { $env:PROM_REPLICAS } else { "1" }
$ComposeFile    = Join-Path $ProjectRoot "config\docker-compose.yml"
$ComposeProj    = if ($env:COMPOSE_PROJECT_NAME) { $env:COMPOSE_PROJECT_NAME } else { "npm-cicd-local" }

$K8sAvailable = $false
if (Get-Command kubectl -ErrorAction SilentlyContinue) {
    kubectl config use-context $KubeContext 2>$null | Out-Null
    $nodeCheck = kubectl get nodes --request-timeout=5s 2>$null
    if ($LASTEXITCODE -eq 0 -and $nodeCheck) {
        $K8sAvailable = $true
    } else {
        Write-Log "[WARN] Kubernetes API ($KubeContext) tidak merespons dalam 5 detik. Melewati fase K8s agar tidak hang." -ForegroundColor Yellow
    }
}

# ==============================================================================
# MODE HIBERNATE: SCALE-DOWN (Matikan Pod, Ollama & Compose Tanpa Hapus Data/PVC)
# ==============================================================================
if ($ScaleDown) {
    Write-Phase "MODE SCALE-DOWN: HIBERNATE LAB (PVC, BUCKET, OLLAMA MODELS & VOLUMES PRESERVED)"

    if ($K8sAvailable) {
        Write-Log "Scale-down Prometheus CR, Monitoring & PGAdmin di '$MonNs' ke 0..." -ForegroundColor Yellow
        kubectl patch prometheus --all -n $MonNs --type='merge' -p '{"spec":{"replicas":0}}' 2>$null | Out-Null
        kubectl scale deployment --all --replicas=0 -n $MonNs 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=0 -n $MonNs 2>$null | Out-Null

        Write-Log "Scale-down MinIO di namespace '$MinioNs' ke 0..." -ForegroundColor Yellow
        kubectl scale deployment --all --replicas=0 -n $MinioNs 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=0 -n $MinioNs 2>$null | Out-Null

        Write-Log "Scale-down AI-Infra di namespace '$AiInfraNs' ke 0..." -ForegroundColor Yellow
        kubectl scale deployment --all --replicas=0 -n $AiInfraNs 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=0 -n $AiInfraNs 2>$null | Out-Null

        Write-Log "Scale-down Argo CD & HashiCorp Vault ke 0..." -ForegroundColor Yellow
        kubectl scale deployment --all --replicas=0 -n argocd 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=0 -n argocd 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=0 -n vault 2>$null | Out-Null
        kubectl scale deployment --all --replicas=0 -n vault 2>$null | Out-Null

        Write-Log "Scale-down Ingress-Nginx Controller ke 0..." -ForegroundColor Yellow
        kubectl scale deployment --all --replicas=0 -n ingress-nginx 2>$null | Out-Null
    }

    if (Get-Command docker -ErrorAction SilentlyContinue) {
        Write-Log "Stopping Ollama container ('ollama-llm')..." -ForegroundColor Yellow
        docker stop ollama-llm 2>$null | Out-Null

        if (Test-Path $ComposeFile) {
            Write-Log "Stopping Docker Compose containers '$ComposeProj' (tanpa menghapus container/volume)..." -ForegroundColor Yellow
            docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj stop 2>$null | Out-Null
        }
    }

    Write-Log "[OK] Seluruh lab berhasil di-hibernate! Bucket MinIO, Vault PVC, model Ollama, dan Docker volumes tetap aman." -ForegroundColor Green
    Write-Log "Jalankan '.\scripts\powershell\uninstall.ps1 -ScaleUp' untuk menghidupkan kembali." -ForegroundColor Cyan
    exit 0
}

# ==============================================================================
# MODE WAKE-UP: SCALE-UP (Hidupkan Kembali Seluruh Pod, Ollama & Docker Compose)
# ==============================================================================
if ($ScaleUp) {
    Write-Phase "MODE SCALE-UP: MENGHIDUPKAN KEMBALI SELURUH LAB"

    if (Get-Command docker -ErrorAction SilentlyContinue) {
        Write-Log "Starting Ollama container ('ollama-llm')..." -ForegroundColor Cyan
        docker start ollama-llm 2>$null | Out-Null

        if (Test-Path $ComposeFile) {
            Write-Log "Starting Docker Compose containers '$ComposeProj'..." -ForegroundColor Cyan
            docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj start 2>$null | Out-Null
        }
    }

    if ($K8sAvailable) {
        Write-Log "Scale-up Ingress-Nginx Controller..." -ForegroundColor Cyan
        kubectl scale deployment --all --replicas=1 -n ingress-nginx 2>$null | Out-Null

        Write-Log "Scale-up HashiCorp Vault & Argo CD..." -ForegroundColor Cyan
        kubectl scale deployment --all --replicas=1 -n vault 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=1 -n vault 2>$null | Out-Null
        kubectl scale deployment --all --replicas=1 -n argocd 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=1 -n argocd 2>$null | Out-Null

        Write-Log "Scale-up AI-Infra di namespace '$AiInfraNs'..." -ForegroundColor Cyan
        kubectl scale deployment --all --replicas=1 -n $AiInfraNs 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=1 -n $AiInfraNs 2>$null | Out-Null

        Write-Log "Scale-up MinIO di '$MinioNs' terlebih dahulu sebelum Thanos & Prometheus..." -ForegroundColor Cyan
        kubectl scale deployment $MonReleaseMin --replicas=1 -n $MinioNs 2>$null | Out-Null
        kubectl rollout status deployment/$MonReleaseMin -n $MinioNs --timeout=120s 2>$null | Out-Null

        kubectl scale deployment --all --replicas=1 -n $MonNs 2>$null | Out-Null
        kubectl scale statefulset --all --replicas=1 -n $MonNs 2>$null | Out-Null
        kubectl patch prometheus --all -n $MonNs --type='merge' -p "{`"spec`":{`"replicas`":$PromReplicas}}" 2>$null | Out-Null
    }

    Write-Log "[OK] Seluruh komponen lab sedang menyala kembali! (Catatan: jalankan ulang install.ps1 bila Vault perlu auto-unseal)." -ForegroundColor Green
    exit 0
}

# ==============================================================================
# MODE KHUSUS: HAPUS RESOURCE SAMPLE ARGOCD SAJA
# ==============================================================================
if ($OnlyArgoSamples) {
    Write-Phase "CLEANING ARGOCD SAMPLE RESOURCES ONLY (MONITORING, MINIO & AI-INFRA PRESERVED)"
    if ($K8sAvailable) {
        Remove-ArgoSampleResources -RemoveArgoCore $false
        Write-Log "[OK] ArgoCD sample applications, projects, and sample namespaces removed." -ForegroundColor Green
    }
    exit 0
}

# ==============================================================================
# PHASE 1: REMOVING ARGO CD & SAMPLE APPLICATION RESOURCES
# ==============================================================================
Write-Phase "PHASE 1: REMOVING ARGO CD & APPLICATION NAMESPACES"
if ($K8sAvailable) {
    Remove-ArgoSampleResources -RemoveArgoCore $true
    Invoke-HelmUninstallFast -ReleaseName "argocd" -Namespace "argocd"
    kubectl delete crd applications.argoproj.io applicationsets.argoproj.io appprojects.argoproj.io applicationsyncwindows.argoproj.io --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/part-of=argocd --ignore-not-found=true 2>$null | Out-Null
    Remove-NamespaceForce -NsName "argocd"
    Write-Log "[OK] Argo CD and sample resources cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 2: REMOVING VAULT, AI-INFRA, LEGACY PGADMIN & ARTEMIS
# ==============================================================================
Write-Phase "PHASE 2: REMOVING VAULT, AI-INFRA, LEGACY PGADMIN & ARTEMIS"
if ($K8sAvailable) {
    Invoke-HelmUninstallFast -ReleaseName "vault" -Namespace "vault"
    Invoke-HelmUninstallFast -ReleaseName "pgadmin" -Namespace "default"
    Invoke-HelmUninstallFast -ReleaseName "artemis" -Namespace "artemis"

    kubectl delete mutatingwebhookconfiguration vault-agent-injector-cfg --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete validatingwebhookconfiguration vault-agent-injector-cfg --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false 2>$null | Out-Null
    kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false 2>$null | Out-Null

    Remove-NamespaceForce -NsName "vault"
    Remove-NamespaceForce -NsName "artemis"
    Remove-NamespaceForce -NsName $AiInfraNs
    Write-Log "[OK] Vault, AI-Infra, legacy PGAdmin & Artemis cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 3: REMOVING MONITORING, PGADMIN ($MonNs) & MINIO ($MinioNs)
# ==============================================================================
Write-Phase "PHASE 3: REMOVING MONITORING ($MonNs) & MINIO ($MinioNs)"
if ($K8sAvailable) {
    foreach ($rel in @($MonReleaseTha, $MonReleaseProm, "prometheus-stack", "pgadmin")) {
        Invoke-HelmUninstallFast -ReleaseName $rel -Namespace $MonNs
    }
    Invoke-HelmUninstallFast -ReleaseName $MonReleaseMin -Namespace $MinioNs

    kubectl delete secret thanos-objstore-config -n $MonNs --ignore-not-found=true --force --grace-period=0 2>$null | Out-Null
    Remove-NamespaceForce -NsName $MonNs
    Remove-NamespaceForce -NsName $MinioNs

    $PromCrds = kubectl get crd -o name 2>$null | Where-Object { $_ -match "monitoring\.coreos\.com" }
    if ($PromCrds) {
        $PromCrds | ForEach-Object { kubectl delete $_ --ignore-not-found=true --wait=false 2>$null | Out-Null }
    }
}
Write-Log "[OK] Monitoring, PGAdmin & MinIO ($MinioNs) stack cleanup completed." -ForegroundColor Green

# ==============================================================================
# PHASE 4: REMOVING INGRESS-NGINX
# ==============================================================================
Write-Phase "PHASE 4: REMOVING INGRESS-NGINX CONTROLLER"
if ($K8sAvailable) {
    Invoke-HelmUninstallFast -ReleaseName "ingress-nginx" -Namespace "ingress-nginx"
    kubectl delete validatingwebhookconfiguration ingress-nginx-admission --ignore-not-found=true --wait=false 2>$null | Out-Null
    Remove-NamespaceForce -NsName "ingress-nginx"
}
Write-Log "[OK] Ingress-Nginx cleanup completed." -ForegroundColor Green

# ==============================================================================
# PHASE 5: CLEANING LOCAL TEMP FILES & GENERATED MANIFESTS
# ==============================================================================
Write-Phase "PHASE 5: CLEANING LOCAL TEMP FILES & GENERATED MANIFESTS"
foreach ($file in @("vault-keys.json", "argo-patch.json")) {
    $targetFile = Join-Path $ProjectRoot $file
    if (Test-Path $targetFile) {
        Remove-Item $targetFile -Force -ErrorAction SilentlyContinue
        Write-Log "[DEL] Removed: $targetFile" -ForegroundColor Yellow
    }
}

$GeneratedMonDir = Join-Path $ProjectRoot "k8s\monitoring"
if (Test-Path $GeneratedMonDir) {
    Remove-Item -Path $GeneratedMonDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "[DEL] Removed generated manifests: $GeneratedMonDir" -ForegroundColor Yellow
}

foreach ($extraPath in @(
    (Join-Path $ProjectRoot "k8s\compose-ingress"),
    (Join-Path $ProjectRoot "k8s\pgadmin-ingress.yaml"),
    (Join-Path $ProjectRoot "k8s\vault-ingress.yaml")
)) {
    if (Test-Path $extraPath) {
        Remove-Item -Path $extraPath -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "[DEL] Removed: $extraPath" -ForegroundColor Yellow
    }
}

# ==============================================================================
# PHASE 6: STOPPING OLLAMA & DOCKER COMPOSE SERVICES (VOLUMES PRESERVED)
# ==============================================================================
Write-Phase "PHASE 6: STOPPING OLLAMA & DOCKER COMPOSE SERVICES (VOLUMES PRESERVED)"
if (Get-Command docker -ErrorAction SilentlyContinue) {
    Write-Log "Stopping Ollama container ('ollama-llm')..." -ForegroundColor Cyan
    docker stop ollama-llm 2>$null | Out-Null

    if (Test-Path $ComposeFile) {
        Write-Log "Stopping Docker Compose stack '$ComposeProj'..." -ForegroundColor Cyan
        docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj down --remove-orphans 2>$null | Out-Null
    }

    $leftoverIds = docker ps -aq --filter "label=com.docker.compose.project=$ComposeProj" 2>$null
    if ($leftoverIds) {
        docker rm -f $leftoverIds 2>$null | Out-Null
    }

    Write-Log "[OK] Ollama & Docker Compose stack '$ComposeProj' stopped (volumes preserved)." -ForegroundColor Green
    docker logout 2>$null | Out-Null
}

Write-Host "`n==================================================================" -ForegroundColor Green
Write-Host " [OK] CLEANUP COMPLETED! (Ollama Models & Docker Volumes Preserved)" -ForegroundColor Green
Write-Host "==================================================================" -ForegroundColor Green