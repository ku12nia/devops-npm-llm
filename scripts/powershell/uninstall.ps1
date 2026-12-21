# ==============================================================================
# DEVOPS, GITOPS, AI-INFRA & OBSERVABILITY LOCAL LAB UNINSTALLER (CLEAN & SAFE)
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

    kubectl delete secret -n $Namespace -l "owner=helm,name=$ReleaseName" --ignore-not-found=true --force --grace-period=0 --request-timeout=10s 2>$null | Out-Null
    helm uninstall $ReleaseName -n $Namespace --ignore-not-found=true --no-hooks --wait=false 2>$null | Out-Null
}

function Remove-CrdForce {
    param([string]$Pattern)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }
    $crds = kubectl get crd -o name --request-timeout=10s 2>$null | Where-Object { $_ -match $Pattern }
    foreach ($crd in $crds) {
        $crdName = $crd -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
        Write-Log "[DEL] Force-cleaning CRD '$crdName'..." -ForegroundColor Yellow

        # 1. Hapus finalizer di semua resource instance milik CRD ini (kalau masih ada)
        $instances = kubectl get $crdName -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"`n"}{end}' --request-timeout=10s 2>$null
        if ($instances) {
            foreach ($item in ($instances -split "`n")) {
                $trimmed = $item.Trim()
                if ($trimmed -and $trimmed.Contains("|")) {
                    $parts = $trimmed -split "\|", 2
                    $ns = $parts[0]
                    $name = $parts[1]
                    if ($ns) {
                        kubectl patch $crdName $name -n $ns -p '{"metadata":{"finalizers":[]}}' --type=merge --request-timeout=10s 2>$null | Out-Null
                        kubectl delete $crdName $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
                    } else {
                        kubectl patch $crdName $name -p '{"metadata":{"finalizers":[]}}' --type=merge --request-timeout=10s 2>$null | Out-Null
                        kubectl delete $crdName $name --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
                    }
                }
            }
        }

        # 2. Hapus finalizer di CRD-nya sendiri lalu force delete
        kubectl patch $crd -p '{"metadata":{"finalizers":[]}}' --type=merge --request-timeout=10s 2>$null | Out-Null
        kubectl delete $crd --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null

        # 3. Fallback: kalau masih ada status Terminating, tunggu sebentar lalu cek ulang
        Start-Sleep -Seconds 1
        $stillThere = kubectl get $crd -o name --request-timeout=5s 2>$null
        if ($stillThere) {
            kubectl patch $crd -p '{"metadata":{"finalizers":null}}' --type=merge --request-timeout=10s 2>$null | Out-Null
        }
    }
}

function Wait-NamespaceDeleted {
    param([string]$NsName, [int]$TimeoutSeconds = 30)
    $elapsed = 0
    while ($elapsed -lt $TimeoutSeconds) {
        $exists = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
        if (-not $exists) {
            Write-Log "[OK] Namespace '$NsName' bersih terhapus." -ForegroundColor Green
            return $true
        }
        Start-Sleep -Seconds 2
        $elapsed += 2
    }
    Write-Log "[WARN] Namespace '$NsName' masih Terminating setelah ${TimeoutSeconds}s." -ForegroundColor Yellow
    return $false
}

function Remove-NamespaceForce {
    param([string]$NsName)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }
    $exists = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
    if (-not $exists) {
        Write-Log "[SKIP] Namespace '$NsName' sudah tidak ada." -ForegroundColor Yellow
        return
    }

    Write-Log "[DEL] Force-cleaning namespace '$NsName'..." -ForegroundColor Yellow

    $pvcs = kubectl get pvc -n $NsName -o jsonpath='{.items[*].metadata.name}' --request-timeout=10s 2>$null
    if ($pvcs) {
        foreach ($pvc in ($pvcs -split "\s+")) {
            if ($pvc) {
                kubectl patch pvc $pvc -n $NsName -p '{"metadata":{"finalizers":null}}' --type=merge --request-timeout=10s 2>$null | Out-Null
            }
        }
    }

    kubectl delete pods,deploy,sts,ds,rs,svc,ing,cm,secret,job,cronjob,pvc --all -n $NsName --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    kubectl delete namespace $NsName --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    Start-Sleep -Seconds 2

    $stillThere = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
    if ($stillThere) {
        Write-Log "[DEL] Namespace '$NsName' masih ada, memaksa /finalize..." -ForegroundColor Yellow
        kubectl patch namespace $NsName -p '{"metadata":{"finalizers":null}}' --type=merge --request-timeout=10s 2>$null | Out-Null
        $nsJson = kubectl get namespace $NsName -o json --request-timeout=10s 2>$null
        if ($nsJson) {
            $obj = $nsJson | ConvertFrom-Json
            $obj.spec.finalizers = @()
            $tmpFile = "$env:TEMP\$NsName-finalize.json"
            $obj | ConvertTo-Json -Depth 20 | Set-Content -Path $tmpFile -Encoding ascii
            kubectl replace --raw "/api/v1/namespaces/$NsName/finalize" -f $tmpFile --request-timeout=10s 2>$null | Out-Null
            Remove-Item $tmpFile -ErrorAction SilentlyContinue
        }
    }

    Wait-NamespaceDeleted -NsName $NsName -TimeoutSeconds 30 | Out-Null
}

function Remove-ArgoSampleResources {
    param([bool]$RemoveArgoCore = $true)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }

    $hasAppCrd = kubectl get crd applications.argoproj.io -o name --request-timeout=5s 2>$null
    if ($hasAppCrd) {
        $appList = kubectl get applications.argoproj.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"`n"}{end}' --request-timeout=10s 2>$null
        if ($appList) {
            foreach ($item in ($appList -split "`n")) {
                $trimmed = $item.Trim()
                if ($trimmed -and $trimmed.Contains("|")) {
                    $parts = $trimmed -split "\|", 2
                    $ns = $parts[0]
                    $name = $parts[1]
                    Write-Log "[DEL] Removing ArgoCD Application '$name' in '$ns'..." -ForegroundColor Yellow
                    kubectl patch application $name -n $ns -p '{"metadata":{"finalizers":[]}}' --type=merge --request-timeout=10s 2>$null | Out-Null
                    kubectl delete application $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
                }
            }
        }
    }

    $hasAppSetCrd = kubectl get crd applicationsets.argoproj.io -o name --request-timeout=5s 2>$null
    if ($hasAppSetCrd) {
        kubectl delete applicationsets.argoproj.io --all -A --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    }

    $hasProjCrd = kubectl get crd appprojects.argoproj.io -o name --request-timeout=5s 2>$null
    if ($hasProjCrd) {
        $projList = kubectl get appprojects.argoproj.io -A -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"`n"}{end}' --request-timeout=10s 2>$null
        if ($projList) {
            foreach ($item in ($projList -split "`n")) {
                $trimmed = $item.Trim()
                if ($trimmed -and $trimmed.Contains("|")) {
                    $parts = $trimmed -split "\|", 2
                    $ns = $parts[0]
                    $name = $parts[1]
                    if (-not $RemoveArgoCore -and $name -eq "default") { continue }
                    Write-Log "[DEL] Removing ArgoCD AppProject '$name' in '$ns'..." -ForegroundColor Yellow
                    kubectl patch appproject $name -n $ns -p '{"metadata":{"finalizers":[]}}' --type=merge --request-timeout=10s 2>$null | Out-Null
                    kubectl delete appproject $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
                }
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
    $nodeCheck = kubectl get nodes --request-timeout=15s 2>$null
    if ($LASTEXITCODE -eq 0 -and $nodeCheck) {
        $K8sAvailable = $true
        Write-Log "[OK] Kubernetes API ($KubeContext) siap." -ForegroundColor Green
    } else {
        Write-Log "[WARN] Kubernetes API ($KubeContext) tidak merespons dalam 15 detik. Melewati fase K8s." -ForegroundColor Yellow
    }
}

# ==============================================================================
# MODE HIBERNATE: SCALE-DOWN
# ==============================================================================
if ($ScaleDown) {
    Write-Phase "MODE SCALE-DOWN: HIBERNATE LAB (PVC, BUCKET, OLLAMA MODELS & VOLUMES PRESERVED)"
    if ($K8sAvailable) {
        kubectl patch prometheus --all -n $MonNs --type='merge' -p '{"spec":{"replicas":0}}' --request-timeout=10s 2>$null | Out-Null
        foreach ($ns in @($MonNs, $MinioNs, $AiInfraNs, "argocd", "ingress-nginx")) {
            Write-Log "Scale-down namespace '$ns' ke 0..." -ForegroundColor Yellow
            kubectl scale deployment --all --replicas=0 -n $ns --request-timeout=10s 2>$null | Out-Null
            kubectl scale statefulset --all --replicas=0 -n $ns --request-timeout=10s 2>$null | Out-Null
        }
    }
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        docker stop ollama-llm 2>$null | Out-Null
        if (Test-Path $ComposeFile) {
            docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj stop 2>$null | Out-Null
        }
    }
    Write-Log "[OK] Lab berhasil di-hibernate." -ForegroundColor Green
    exit 0
}

# ==============================================================================
# MODE WAKE-UP: SCALE-UP
# ==============================================================================
if ($ScaleUp) {
    Write-Phase "MODE SCALE-UP: MENGHIDUPKAN KEMBALI SELURUH LAB"
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        docker start ollama-llm 2>$null | Out-Null
        if (Test-Path $ComposeFile) {
            docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj start 2>$null | Out-Null
        }
    }
    if ($K8sAvailable) {
        foreach ($ns in @("ingress-nginx", "argocd", $AiInfraNs, $MinioNs, $MonNs)) {
            Write-Log "Scale-up namespace '$ns' ke 1..." -ForegroundColor Cyan
            kubectl scale statefulset --all --replicas=1 -n $ns --request-timeout=10s 2>$null | Out-Null
            kubectl scale deployment --all --replicas=1 -n $ns --request-timeout=10s 2>$null | Out-Null
        }
        kubectl patch prometheus --all -n $MonNs --type='merge' -p "{`"spec`":{`"replicas`":$PromReplicas}}" --request-timeout=10s 2>$null | Out-Null
    }
    Write-Log "[OK] Seluruh komponen lab sedang menyala kembali." -ForegroundColor Green
    exit 0
}

# ==============================================================================
# MODE KHUSUS: HAPUS RESOURCE SAMPLE ARGOCD SAJA
# ==============================================================================
if ($OnlyArgoSamples) {
    Write-Phase "CLEANING ARGOCD SAMPLE RESOURCES ONLY"
    if ($K8sAvailable) {
        Remove-ArgoSampleResources -RemoveArgoCore $false
        Write-Log "[OK] ArgoCD sample resources removed." -ForegroundColor Green
    }
    exit 0
}

# ==============================================================================
# PHASE 1: REMOVING ARGO CD & SAMPLE APPLICATION RESOURCES
# ==============================================================================
Write-Phase "PHASE 1: REMOVING ARGO CD & APPLICATION NAMESPACES"
if ($K8sAvailable) {
    $hasArgoNs = kubectl get namespace argocd -o name --request-timeout=5s 2>$null
    if ($hasArgoNs) {
        Write-Log "[INFO] Namespace 'argocd' ditemukan, membersihkan..." -ForegroundColor Cyan
        Remove-ArgoSampleResources -RemoveArgoCore $true
        Write-Log "[INFO] Menjalankan Helm uninstall argocd..." -ForegroundColor Cyan
        Invoke-HelmUninstallFast -ReleaseName "argocd" -Namespace "argocd"
        kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/part-of=argocd --ignore-not-found=true --request-timeout=10s 2>$null | Out-Null
        Remove-NamespaceForce -NsName "argocd"
    } else {
        Write-Log "[SKIP] Namespace 'argocd' sudah tidak ada." -ForegroundColor Yellow
    }

    # Pastikan namespace aplikasi selalu dibersihkan meski argocd sudah tidak ada
    foreach ($sampleNs in @("dev-apps", "staging-apps", "prod-apps", "sample-app", "npm-app", "demo-apps")) {
        Remove-NamespaceForce -NsName $sampleNs
    }

    Write-Log "[INFO] Membersihkan sisa CRD argoproj.io..." -ForegroundColor Cyan
    Remove-CrdForce -Pattern "argoproj\.io"
    Write-Log "[OK] Argo CD cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 2: REMOVING VAULT ($MinioNs + legacy 'vault'), AI-INFRA, LEGACY PGADMIN & ARTEMIS
# ==============================================================================
Write-Phase "PHASE 2: REMOVING VAULT ($MinioNs), AI-INFRA, LEGACY PGADMIN & ARTEMIS"
if ($K8sAvailable) {
    Invoke-HelmUninstallFast -ReleaseName "vault" -Namespace $MinioNs
    Invoke-HelmUninstallFast -ReleaseName "vault" -Namespace "vault"
    Invoke-HelmUninstallFast -ReleaseName "pgadmin" -Namespace "default"
    Invoke-HelmUninstallFast -ReleaseName "artemis" -Namespace "artemis"

    kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration vault-agent-injector-cfg --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
    kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null

    Remove-NamespaceForce -NsName "vault"
    Remove-NamespaceForce -NsName "artemis"
    Remove-NamespaceForce -NsName $AiInfraNs
    Write-Log "[OK] Vault, AI-Infra, legacy PGAdmin & Artemis cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 3: REMOVING MONITORING ($MonNs) & DEVOPS/MINIO ($MinioNs)
# ==============================================================================
Write-Phase "PHASE 3: REMOVING MONITORING ($MonNs) & DEVOPS/MINIO ($MinioNs)"
if ($K8sAvailable) {
    $hasMonNs = kubectl get namespace $MonNs -o name --request-timeout=5s 2>$null
    if ($hasMonNs) {
        foreach ($rel in @($MonReleaseTha, $MonReleaseProm, "prometheus-stack", "pgadmin")) {
            Invoke-HelmUninstallFast -ReleaseName $rel -Namespace $MonNs
        }
        kubectl delete secret thanos-objstore-config -n $MonNs --ignore-not-found=true --force --grace-period=0 --request-timeout=10s 2>$null | Out-Null
        Remove-NamespaceForce -NsName $MonNs
    } else {
        Write-Log "[SKIP] Namespace '$MonNs' sudah tidak ada." -ForegroundColor Yellow
    }

    $hasMinioNs = kubectl get namespace $MinioNs -o name --request-timeout=5s 2>$null
    if ($hasMinioNs) {
        Invoke-HelmUninstallFast -ReleaseName $MonReleaseMin -Namespace $MinioNs
        Remove-NamespaceForce -NsName $MinioNs
    } else {
        Write-Log "[SKIP] Namespace '$MinioNs' sudah tidak ada." -ForegroundColor Yellow
    }

    Write-Log "[INFO] Membersihkan sisa CRD monitoring.coreos.com..." -ForegroundColor Cyan
    Remove-CrdForce -Pattern "monitoring\.coreos\.com"
    Write-Log "[OK] Monitoring, PGAdmin & DevOps (Vault + MinIO) cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 4: REMOVING INGRESS-NGINX
# ==============================================================================
Write-Phase "PHASE 4: REMOVING INGRESS-NGINX CONTROLLER"
if ($K8sAvailable) {
    $hasIngNs = kubectl get namespace "ingress-nginx" -o name --request-timeout=5s 2>$null
    if ($hasIngNs) {
        Invoke-HelmUninstallFast -ReleaseName "ingress-nginx" -Namespace "ingress-nginx"
        kubectl delete validatingwebhookconfiguration ingress-nginx-admission --ignore-not-found=true --wait=false --request-timeout=10s 2>$null | Out-Null
        Remove-NamespaceForce -NsName "ingress-nginx"
    } else {
        Write-Log "[SKIP] Namespace 'ingress-nginx' sudah tidak ada." -ForegroundColor Yellow
    }
    Write-Log "[OK] Ingress-Nginx cleanup completed." -ForegroundColor Green
}

# ==============================================================================
# PHASE 5: CLEANING LOCAL TEMP FILES
# ==============================================================================
Write-Phase "PHASE 5: CLEANING LOCAL TEMP FILES"
foreach ($file in @("vault-keys.json", "argo-patch.json")) {
    $targetFile = Join-Path $ProjectRoot $file
    if (Test-Path $targetFile) {
        Remove-Item $targetFile -Force -ErrorAction SilentlyContinue
        Write-Log "[DEL] Removed: $targetFile" -ForegroundColor Yellow
    }
}
Write-Log "[OK] Generated manifests in k8s\ preserved for quick re-apply." -ForegroundColor Green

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