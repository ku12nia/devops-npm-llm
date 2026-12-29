# ==============================================================================
# DEVOPS, GITOPS, & OBSERVABILITY LOCAL LAB UNINSTALLER (CLEAN & SAFE)
#
# Usage:
#   .\scripts\powershell\uninstall.ps1                  -> Full cleanup (K8s + Ollama + Docker Compose)
#   .\scripts\powershell\uninstall.ps1 -ScaleDown       -> Matikan semua pod, Ollama & Compose (data/PVC aman)
#   .\scripts\powershell\uninstall.ps1 -ScaleUp         -> Nyalakan kembali semua pod, Ollama & Compose
#   .\scripts\powershell\uninstall.ps1 -OnlyArgoSamples -> Hapus resource sample ArgoCD saja
#   .\scripts\powershell\uninstall.ps1 -ResetWsl        -> Full cleanup + wsl --shutdown
# ==============================================================================
param (
    [switch]$ScaleDown,
    [switch]$ScaleUp,
    [switch]$OnlyArgoSamples,
    [switch]$ResetWsl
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

    $null = cmd /c "kubectl delete secret -n $Namespace -l owner=helm,name=$ReleaseName --ignore-not-found=true --force --grace-period=0 --request-timeout=10s 2>nul"
    $null = cmd /c "helm uninstall $ReleaseName -n $Namespace --ignore-not-found=true --no-hooks --wait=false 2>nul"
}

function Clear-MonitoringCrds {
    param([string]$Namespace = "monitoring")

    Write-Log "[DEL] Melepas finalizer & force-deleting pod di namespace '$Namespace'..." -ForegroundColor Yellow
    $nullPatchFile = "$env:TEMP\null-finalizer-patch.json"
    '{"metadata":{"finalizers":null}}' | Set-Content -Path $nullPatchFile -Encoding ascii

    $pods = kubectl get pods -n $Namespace -o jsonpath='{.items[*].metadata.name}' --request-timeout=10s 2>$null
    if ($pods) {
        foreach ($p in ($pods -split '\s+')) {
            if ($p) {
                kubectl patch pod $p -n $Namespace --patch-file $nullPatchFile --type=merge --request-timeout=10s 2>$null | Out-Null
            }
        }
        kubectl delete pods --all -n $Namespace --force --grace-period=0 --ignore-not-found=true --request-timeout=10s 2>$null | Out-Null
    }

    Write-Log "[DEL] Removing the finalizer & deleting the monitoring.coreos.com CRD." -ForegroundColor Yellow
    $crdPatchFile = "$env:TEMP\crd-finalizer-patch.json"
    '{"metadata":{"finalizers":[]}}' | Set-Content -Path $crdPatchFile -Encoding ascii

    $crdNames = kubectl get crd -o name --request-timeout=10s 2>$null | Where-Object { $_ -match "monitoring\.coreos\.com" }
    foreach ($crd in $crdNames) {
        $c = $crd -replace '^customresourcedefinition\.apiextensions\.k8s\.io/', ''
        kubectl patch crd $c --patch-file $crdPatchFile --type=merge --request-timeout=10s 2>$null | Out-Null
        kubectl delete crd $c --force --grace-period=0 --wait=false --ignore-not-found=true --request-timeout=10s 2>$null | Out-Null
    }

    Remove-Item $nullPatchFile, $crdPatchFile -ErrorAction SilentlyContinue
}

function Remove-CrdForce {
    param([string]$Pattern)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }

    $patchFile = "$env:TEMP\crd-finalizer-patch.json"
    '{"metadata":{"finalizers":[]}}' | Set-Content -Path $patchFile -Encoding ascii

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
                        $null = cmd /c "kubectl patch $crdName $name -n $ns --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
                        $null = cmd /c "kubectl delete $crdName $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
                    } else {
                        $null = cmd /c "kubectl patch $crdName $name --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
                        $null = cmd /c "kubectl delete $crdName $name --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
                    }
                }
            }
        }

        # 2. Hapus finalizer di CRD-nya sendiri lalu force delete
        $null = cmd /c "kubectl patch crd $crdName --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
        $null = cmd /c "kubectl delete crd $crdName --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
    }

    Remove-Item $patchFile -ErrorAction SilentlyContinue
}

function Wait-NamespaceDeleted {
    param([string]$NsName, [int]$TimeoutSeconds = 30)
    $elapsed = 0
    while ($elapsed -lt $TimeoutSeconds) {
        $exists = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
        if (-not $exists) {
            Write-Log "[OK] Namespace '$NsName' completely erased." -ForegroundColor Green
            return $true
        }
        Start-Sleep -Seconds 2
        $elapsed += 2
    }
    Write-Log "[WARN] Namespace '$NsName' still terminating after ${TimeoutSeconds}s." -ForegroundColor Yellow
    return $false
}

function Remove-NamespaceForce {
    param([string]$NsName)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }
    $exists = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
    if (-not $exists) {
        Write-Log "[SKIP] Namespace '$NsName' it's no longer there." -ForegroundColor Yellow
        return
    }

    Write-Log "[DEL] Force-cleaning namespace '$NsName'..." -ForegroundColor Yellow

    $nullPatchFile = "$env:TEMP\null-finalizer-patch.json"
    '{"metadata":{"finalizers":null}}' | Set-Content -Path $nullPatchFile -Encoding ascii

    $pvcs = kubectl get pvc -n $NsName -o jsonpath='{.items[*].metadata.name}' --request-timeout=10s 2>$null
    if ($pvcs) {
        foreach ($pvc in ($pvcs -split "\s+")) {
            if ($pvc) {
                $null = cmd /c "kubectl patch pvc $pvc -n $NsName --patch-file `"$nullPatchFile`" --type=merge --request-timeout=10s 2>nul"
            }
        }
    }

    $null = cmd /c "kubectl delete pods,deploy,sts,ds,rs,svc,ing,cm,secret,job,cronjob,pvc --all -n $NsName --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
    $null = cmd /c "kubectl delete namespace $NsName --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
    Start-Sleep -Seconds 2

    $stillThere = kubectl get namespace $NsName -o name --request-timeout=5s 2>$null
    if ($stillThere) {
        Write-Log "[DEL] Namespace '$NsName' masih ada, memaksa /finalize." -ForegroundColor Yellow
        $null = cmd /c "kubectl patch namespace $NsName --patch-file `"$nullPatchFile`" --type=merge --request-timeout=10s 2>nul"
        $nsJson = kubectl get namespace $NsName -o json --request-timeout=10s 2>$null
        if ($nsJson) {
            $obj = $nsJson | ConvertFrom-Json
            $obj.spec.finalizers = @()
            $tmpFile = "$env:TEMP\$NsName-finalize.json"
            $obj | ConvertTo-Json -Depth 20 | Set-Content -Path $tmpFile -Encoding ascii
            $null = cmd /c "kubectl replace --raw /api/v1/namespaces/$NsName/finalize -f `"$tmpFile`" --request-timeout=10s 2>nul"
            Remove-Item $tmpFile -ErrorAction SilentlyContinue
        }
    }

    Remove-Item $nullPatchFile -ErrorAction SilentlyContinue
    Wait-NamespaceDeleted -NsName $NsName -TimeoutSeconds 30 | Out-Null
}

function Remove-ArgoSampleResources {
    param([bool]$RemoveArgoCore = $true)
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) { return }

    $patchFile = "$env:TEMP\argo-finalizer-patch.json"
    '{"metadata":{"finalizers":[]}}' | Set-Content -Path $patchFile -Encoding ascii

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
                    $null = cmd /c "kubectl patch application $name -n $ns --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
                    $null = cmd /c "kubectl delete application $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
                }
            }
        }
    }

    $hasAppSetCrd = kubectl get crd applicationsets.argoproj.io -o name --request-timeout=5s 2>$null
    if ($hasAppSetCrd) {
        $null = cmd /c "kubectl delete applicationsets.argoproj.io --all -A --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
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
                    $null = cmd /c "kubectl patch appproject $name -n $ns --patch-file `"$patchFile`" --type=merge --request-timeout=10s 2>nul"
                    $null = cmd /c "kubectl delete appproject $name -n $ns --force --grace-period=0 --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
                }
            }
        }
    }

    Remove-Item $patchFile -ErrorAction SilentlyContinue

    foreach ($sampleNs in @("dev-apps", "staging-apps", "prod-apps", "sample-app", "npm-app", "demo-apps")) {
        Remove-NamespaceForce -NsName $sampleNs
    }
}

$ProjectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $ProjectRoot
$EnvFile = Join-Path $ProjectRoot ".env"

try {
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
            Write-Log "[WARN] Kubernetes API ($KubeContext) didn't respond in 15 seconds. Skipping the K8s phase." -ForegroundColor Yellow
        }
    }

    # ==============================================================================
    # MODE HIBERNATE: SCALE-DOWN
    # ==============================================================================
    if ($ScaleDown) {
        Write-Phase "MODE SCALE-DOWN: HIBERNATE LAB (PVC, BUCKET, OLLAMA MODELS & VOLUMES PRESERVED)"
        if ($K8sAvailable) {
            $null = cmd /c "kubectl patch prometheus --all -n $MonNs --type=merge -p {`"spec`":{`"replicas`":0}} --request-timeout=10s 2>nul"
            foreach ($ns in @($MonNs, $MinioNs, "argocd", "ingress-nginx")) {
                Write-Log "Scale-down namespace '$ns' ke 0." -ForegroundColor Yellow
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
        Write-Log "[OK] The lab has been put into hibernation." -ForegroundColor Green
        exit 0
    }

    # ==============================================================================
    # MODE WAKE-UP: SCALE-UP
    # ==============================================================================
    if ($ScaleUp) {
        Write-Phase "MODE SCALE-UP: BRINGING THE WHOLE LAB BACK TO LIFE"
        if (Get-Command docker -ErrorAction SilentlyContinue) {
            docker start ollama-llm 2>$null | Out-Null
            if (Test-Path $ComposeFile) {
                docker compose -f $ComposeFile --env-file $EnvFile --project-directory $ProjectRoot -p $ComposeProj start 2>$null | Out-Null
            }
        }
        if ($K8sAvailable) {
            foreach ($ns in @("ingress-nginx", "argocd", $MinioNs, $MonNs)) {
                Write-Log "Scale-up namespace '$ns' on 1." -ForegroundColor Cyan
                kubectl scale statefulset --all --replicas=1 -n $ns --request-timeout=10s 2>$null | Out-Null
                kubectl scale deployment --all --replicas=1 -n $ns --request-timeout=10s 2>$null | Out-Null
            }
            $null = cmd /c "kubectl patch prometheus --all -n $MonNs --type=merge -p {`"spec`":{`"replicas`":$PromReplicas}} --request-timeout=10s 2>nul"
        }
        Write-Log "[OK] All the lab components are lighting up again." -ForegroundColor Green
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
            Write-Log "[INFO] Namespace 'argocd' found, cleaning up." -ForegroundColor Cyan
            Remove-ArgoSampleResources -RemoveArgoCore $true
            Write-Log "[INFO] Running Helm uninstall argocd." -ForegroundColor Cyan
            Invoke-HelmUninstallFast -ReleaseName "argocd" -Namespace "argocd"
            $null = cmd /c "kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/part-of=argocd --ignore-not-found=true --request-timeout=10s 2>nul"
            Remove-NamespaceForce -NsName "argocd"
        } else {
            Write-Log "[SKIP] The 'argocd' namespace no longer exists." -ForegroundColor Yellow
        }

        foreach ($sampleNs in @("dev-apps", "staging-apps", "prod-apps", "sample-app", "npm-app", "demo-apps")) {
            Remove-NamespaceForce -NsName $sampleNs
        }

        Write-Log "[INFO] Cleaning up leftover CRD argoproj.io." -ForegroundColor Cyan
        Remove-CrdForce -Pattern "argoproj\.io"
        Write-Log "[OK] Argo CD cleanup completed." -ForegroundColor Green
    }

    # ==============================================================================
    # PHASE 2: REMOVING VAULT ($MinioNs + legacy 'vault'), LEGACY PGADMIN & ARTEMIS
    # ==============================================================================
    Write-Phase "PHASE 2: REMOVING VAULT ($MinioNs), LEGACY PGADMIN & ARTEMIS"
    if ($K8sAvailable) {
        Invoke-HelmUninstallFast -ReleaseName "vault" -Namespace $MinioNs
        Invoke-HelmUninstallFast -ReleaseName "vault" -Namespace "vault"
        Invoke-HelmUninstallFast -ReleaseName "pgadmin" -Namespace "default"
        Invoke-HelmUninstallFast -ReleaseName "artemis" -Namespace "artemis"

        $null = cmd /c "kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration vault-agent-injector-cfg --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
        $null = cmd /c "kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
        $null = cmd /c "kubectl delete mutatingwebhookconfiguration,validatingwebhookconfiguration -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
        $null = cmd /c "kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
        $null = cmd /c "kubectl delete clusterrole,clusterrolebinding -l app.kubernetes.io/name=vault-agent-injector --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"

        Remove-NamespaceForce -NsName "vault"
        Remove-NamespaceForce -NsName "artemis"
        Write-Log "[OK] Vault, legacy PGAdmin & Artemis cleanup completed." -ForegroundColor Green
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
            $null = cmd /c "kubectl delete secret thanos-objstore-config -n $MonNs --ignore-not-found=true --force --grace-period=0 --request-timeout=10s 2>nul"
            Clear-MonitoringCrds -Namespace $MonNs
            Remove-NamespaceForce -NsName $MonNs
        } else {
            Write-Log "[SKIP] Namespace '$MonNs' it's no longer there." -ForegroundColor Yellow
        }

        $hasMinioNs = kubectl get namespace $MinioNs -o name --request-timeout=5s 2>$null
        if ($hasMinioNs) {
            Invoke-HelmUninstallFast -ReleaseName $MonReleaseMin -Namespace $MinioNs
            Remove-NamespaceForce -NsName $MinioNs
        } else {
            Write-Log "[SKIP] Namespace '$MinioNs' it's no longer there." -ForegroundColor Yellow
        }

        Write-Log "[INFO] Cleaning up leftover CRD monitoring.coreos.com." -ForegroundColor Cyan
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
            $null = cmd /c "kubectl delete validatingwebhookconfiguration ingress-nginx-admission --ignore-not-found=true --wait=false --request-timeout=10s 2>nul"
            Remove-NamespaceForce -NsName "ingress-nginx"
        } else {
            Write-Log "[SKIP] Namespace 'ingress-nginx' it's no longer there." -ForegroundColor Yellow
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

    if ($ResetWsl) {
        Write-Phase "PHASE 7: SHUTDOWN WSL & RESET KUBELET CACHE"
        wsl --shutdown
        Write-Log "[OK] WSL turned off." -ForegroundColor Green
    } else {
        Write-Log "[SKIP] Phase 7 (wsl --shutdown) skipped. Use the -ResetWsl flag if you want to activate it." -ForegroundColor DarkGray
    }
}
catch {
    Write-Host "[ERROR] Script stopped at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Write-Host "[INFO] uninstall.ps1 finished running." -ForegroundColor Cyan
}