[CmdletBinding()]
param(
    [string]$ClusterName = 'liveops-arena',
    [string]$RunId = '',
    [switch]$KeepCluster
)

$ErrorActionPreference = 'Continue'

function Refresh-ProcessPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if (-not [string]::IsNullOrWhiteSpace($machinePath)) { $parts += $machinePath }
    if (-not [string]::IsNullOrWhiteSpace($userPath)) { $parts += $userPath }
    if ($parts.Count -gt 0) {
        $env:Path = ($parts -join ';')
    }
}

Refresh-ProcessPath

foreach ($tool in @('docker', 'kubectl', 'kind', 'helm', 'git')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required CLI '$tool' was not found on PATH."
    }
}

function Invoke-Checked {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][scriptblock]$Command
    )
    $out = & $Command 2>&1
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        $msg = ($out | ForEach-Object { $_.ToString() }) -join "`n"
        throw "$Label failed (exit $rc):`n$msg"
    }
    return $out
}

function Invoke-CheckedRetry {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][scriptblock]$Command,
        [int]$MaxAttempts = 3,
        [int]$DelaySeconds = 5
    )
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $out = & $Command 2>&1
        $rc = $LASTEXITCODE
        if ($rc -eq 0) {
            return $out
        }
        $msg = ($out | ForEach-Object { $_.ToString() }) -join "`n"
        if ($attempt -eq $MaxAttempts) {
            throw "$Label failed after $MaxAttempts attempts (exit $rc):`n$msg"
        }
        Write-Host "WARNING: $Label attempt $attempt/$MaxAttempts failed (exit $rc); retrying in ${DelaySeconds}s..."
        Start-Sleep -Seconds $DelaySeconds
    }
}

function New-EphemeralPassword {
    $bytes = New-Object byte[] 12
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return 'GrafanaLocal!' + (-join ($bytes | ForEach-Object { $_.ToString('x2') }))
}

function Test-HttpEndpoint {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [string]$Method = 'GET',
        [string]$JsonBody = '',
        [hashtable]$Headers = @{}
    )
    $tmpDir = [System.IO.Path]::GetTempPath()
    $id = [System.Guid]::NewGuid().ToString('N')
    $hdrFile = Join-Path $tmpDir "liveops-k8s-hdr-$id.txt"
    $bodyFile = Join-Path $tmpDir "liveops-k8s-body-$id.txt"
    $reqFile = Join-Path $tmpDir "liveops-k8s-req-$id.json"
    $cfgFile = Join-Path $tmpDir "liveops-k8s-cfg-$id.txt"

    try {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $cfgLines = New-Object System.Collections.Generic.List[string]
        $cfgLines.Add('silent')
        $cfgLines.Add('show-error')
        $cfgLines.Add('globoff')
        $cfgLines.Add("request = `"$Method`"")
        $cfgLines.Add("url = `"$Url`"")
        $cfgLines.Add("dump-header = `"$($hdrFile -replace '\\', '/')`"")
        $cfgLines.Add("output = `"$($bodyFile -replace '\\', '/')`"")
        $cfgLines.Add('connect-timeout = 5')
        $cfgLines.Add('max-time = 15')

        foreach ($k in $Headers.Keys) {
            $safeVal = ([string]$Headers[$k]).Replace('\', '\\').Replace('"', '\"')
            $cfgLines.Add("header = `"$k`: $safeVal`"")
        }
        if (-not [string]::IsNullOrEmpty($JsonBody)) {
            [System.IO.File]::WriteAllText($reqFile, $JsonBody, $utf8NoBom)
            $cfgLines.Add("data-binary = `"@$($reqFile -replace '\\', '/')`"")
        }

        [System.IO.File]::WriteAllText($cfgFile, ($cfgLines -join "`n") + "`n", $utf8NoBom)
        $meta = & curl.exe -K $cfgFile -w '%{http_code}|%{time_total}' 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "curl.exe failed calling $Method $Url`: $meta"
        }
        $metaStdout = $meta | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
        $metaParts = ($metaStdout | Select-Object -Last 1).ToString().Trim().Split('|')
        $rawBody = if (Test-Path $bodyFile) { [System.IO.File]::ReadAllText($bodyFile) } else { '' }
        $parsedJson = $null
        if (-not [string]::IsNullOrWhiteSpace($rawBody)) {
            try { $parsedJson = $rawBody | ConvertFrom-Json } catch { $parsedJson = $null }
        }
        return [PSCustomObject]@{
            StatusCode = [int]$metaParts[0]
            DurationMs = [Math]::Round([double]$metaParts[1] * 1000.0, 2)
            RawBody    = $rawBody
            Json       = $parsedJson
        }
    } finally {
        Remove-Item $hdrFile, $bodyFile, $reqFile, $cfgFile -Force -ErrorAction SilentlyContinue
    }
}

function Run-BoundedK6AndPoll {
    param(
        [string]$K6ScriptText,
        [int]$Rps,
        [int]$DurationSec,
        [int]$MaxVus,
        [string]$Namespace
    )

    Write-Host "Starting bounded k6 burst: ${Rps} RPS for ${DurationSec}s (maxVUs=${MaxVus})..."
    $job = Start-Job -ScriptBlock {
        param($scriptBody, $rate, $dur, $vus)
        $scriptBody | & docker run --rm -i `
            -e 'BASE_URL=http://host.docker.internal:18080' `
            -e "K6_RPS=$rate" `
            -e "K6_DURATION_SEC=$dur" `
            -e "K6_MAX_VUS=$vus" `
            grafana/k6:latest run - 2>&1
        return [PSCustomObject]@{
            ExitCode = $LASTEXITCODE
        }
    } -ArgumentList $K6ScriptText, $Rps, $DurationSec, $MaxVus

    $hpaSamples = New-Object System.Collections.Generic.List[object]
    $peakReplicas = 2
    $peakCpuPct = 0

    $pollLoop = 0
    while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') {
        $pollLoop++
        Start-Sleep -Seconds 5
        $nowStr = ([DateTimeOffset]::UtcNow).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $hpaRaw = & kubectl -n $Namespace get hpa -o json 2>$null
        $topRaw = (& kubectl -n $Namespace top pods --no-headers 2>$null | ForEach-Object { $_.ToString().Trim() }) -join ' ; '
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($hpaRaw)) {
            $hpaList = @(($hpaRaw | ConvertFrom-Json).items)
            if ($hpaList.Count -gt 0 -and $null -ne $hpaList[0]) {
                $hpa = $hpaList[0]
                $curRep = [int]$hpa.status.currentReplicas
                $desRep = [int]$hpa.status.desiredReplicas
                $cpuPct = 0
                if ($hpa.status.currentMetrics) {
                    foreach ($m in $hpa.status.currentMetrics) {
                        if ($m.resource -and $m.resource.name -eq 'cpu' -and $null -ne $m.resource.current.averageUtilization) {
                            $cpuPct = [int]$m.resource.current.averageUtilization
                        }
                    }
                }
                if ($curRep -gt $peakReplicas) { $peakReplicas = $curRep }
                if ($desRep -gt $peakReplicas) { $peakReplicas = $desRep }
                if ($cpuPct -gt $peakCpuPct) { $peakCpuPct = $cpuPct }
                $hpaSamples.Add([ordered]@{
                    timestamp_utc       = $nowStr
                    current_replicas    = $curRep
                    desired_replicas    = $desRep
                    cpu_utilization_pct = $cpuPct
                    top_pods            = $topRaw
                })
                Write-Host ("  [HPA Poll #{0} @ {1}] current={2} desired={3} cpu={4}% | {5}" -f $pollLoop, $nowStr, $curRep, $desRep, $cpuPct, $topRaw)
            }
        }
    }

    # Extra 25s observation window after k6 ends to capture HPA scale tick cleanly
    for ($after = 1; $after -le 5; $after++) {
        Start-Sleep -Seconds 5
        $nowStr = ([DateTimeOffset]::UtcNow).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $hpaRaw = & kubectl -n $Namespace get hpa -o json 2>$null
        $topRaw = (& kubectl -n $Namespace top pods --no-headers 2>$null | ForEach-Object { $_.ToString().Trim() }) -join ' ; '
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($hpaRaw)) {
            $hpaList = @(($hpaRaw | ConvertFrom-Json).items)
            if ($hpaList.Count -gt 0 -and $null -ne $hpaList[0]) {
                $hpa = $hpaList[0]
                $curRep = [int]$hpa.status.currentReplicas
                $desRep = [int]$hpa.status.desiredReplicas
                $cpuPct = 0
                if ($hpa.status.currentMetrics) {
                    foreach ($m in $hpa.status.currentMetrics) {
                        if ($m.resource -and $m.resource.name -eq 'cpu' -and $null -ne $m.resource.current.averageUtilization) {
                            $cpuPct = [int]$m.resource.current.averageUtilization
                        }
                    }
                }
                if ($curRep -gt $peakReplicas) { $peakReplicas = $curRep }
                if ($desRep -gt $peakReplicas) { $peakReplicas = $desRep }
                if ($cpuPct -gt $peakCpuPct) { $peakCpuPct = $cpuPct }
                $hpaSamples.Add([ordered]@{
                    timestamp_utc       = $nowStr
                    current_replicas    = $curRep
                    desired_replicas    = $desRep
                    cpu_utilization_pct = $cpuPct
                    top_pods            = $topRaw
                })
                Write-Host ("  [HPA Post-Load #{0} @ {1}] current={2} desired={3} cpu={4}% | {5}" -f $after, $nowStr, $curRep, $desRep, $cpuPct, $topRaw)
            }
        }
    }

    $null = Wait-Job $job
    $jobOut = Receive-Job $job
    Remove-Job $job -Force

    $exitObj = $jobOut | Where-Object { $_ -is [PSCustomObject] -and $null -ne $_.ExitCode } | Select-Object -Last 1
    $k6Exit = if ($exitObj) { [int]$exitObj.ExitCode } else { 0 }
    $lines = $jobOut | Where-Object { $_ -isnot [PSCustomObject] -or $null -eq $_.ExitCode } | ForEach-Object { $_.ToString() }
    $cleanText = (($lines -join "`n") -replace '\x1B\[[0-9;]*[A-Za-z]', '')
    if ($k6Exit -ne 0) {
        throw "k6 burst failed with exit code $k6Exit`:`n$cleanText"
    }

    $jsonMatch = [regex]::Match($cleanText, '===LIVEOPS_K6_K8S_JSON_START===\s*(.*?)\s*===LIVEOPS_K6_K8S_JSON_END===', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if (-not $jsonMatch.Success) {
        throw "Failed to extract JSON summary from k6 output."
    }

    return [PSCustomObject]@{
        K6Summary    = ($jsonMatch.Groups[1].Value | ConvertFrom-Json)
        K6Text       = $cleanText
        PeakReplicas = $peakReplicas
        PeakCpuPct   = $peakCpuPct
        HpaSamples   = $hpaSamples
    }
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$gitCommit = (git -C $repoRoot rev-parse --short HEAD).Trim()
$sessionStartUtc = [DateTimeOffset]::UtcNow
if ([string]::IsNullOrWhiteSpace($RunId)) {
    $RunId = $sessionStartUtc.ToString('yyyyMMddTHHmm') + 'Z-kind-local'
}
$evidenceDir = Join-Path $repoRoot ("docs\evidence\" + $RunId)

$ephemeralGrafanaPass = New-EphemeralPassword
$tempFiles = New-Object System.Collections.Generic.List[string]
$kindDeletedCleanly = $false

try {
    Write-Host '=== LiveOps Sandbox Phase 2A Local kind Rehearsal ==='
    Write-Host "RunId=$RunId | Commit=$gitCommit | Cluster=$ClusterName | Target AWS Spend=THB 0"

    # 1. Clean slate kind + build once image
    Write-Host '=== Step 1: Build liveops-demo-api:v1.0.0-stable & Boot kind Cluster ==='
    $null = & kind delete cluster --name $ClusterName 2>&1

    $null = Invoke-Checked -Label 'docker build demo-api stable' -Command {
        & docker build --platform linux/amd64 `
            --build-arg 'RELEASE_VERSION=v1.0.0-stable' `
            --build-arg 'RELEASE_CHANNEL=stable' `
            --build-arg "GIT_COMMIT=$gitCommit" `
            --build-arg 'FAULT_INJECTION_ENABLED=false' `
            -t 'liveops-demo-api:v1.0.0-stable' `
            (Join-Path $repoRoot 'apps\demo-api')
    }
    $imageId = (& docker image inspect 'liveops-demo-api:v1.0.0-stable' --format '{{.Id}}').Trim()
    Write-Host "Built local image: liveops-demo-api:v1.0.0-stable ($imageId)"

    $null = Invoke-Checked -Label 'kind create cluster' -Command {
        & kind create cluster --name $ClusterName --config (Join-Path $repoRoot 'gitops\kind\cluster-config.yaml') --wait 120s
    }
    $null = Invoke-Checked -Label 'kind load docker-image' -Command {
        & kind load docker-image 'liveops-demo-api:v1.0.0-stable' --name $ClusterName
    }
    $null = Invoke-Checked -Label 'wait node ready' -Command {
        & kubectl wait --for=condition=Ready node --all --timeout=120s
    }
    $null = Invoke-Checked -Label 'wait coredns ready' -Command {
        & kubectl -n kube-system rollout status deploy/coredns --timeout=120s
    }

    # 2. Install Metrics Server with kubelet insecure TLS and 15s resolution
    Write-Host '=== Step 2: Install Metrics Server (15s Resolution) ==='
    $null = Invoke-CheckedRetry -Label 'apply metrics-server' -Command {
        & kubectl apply -f 'https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml'
    }
    $msDeploy = (& kubectl -n kube-system get deploy metrics-server -o json) | ConvertFrom-Json
    $currentArgs = New-Object System.Collections.Generic.List[string]
    foreach ($a in $msDeploy.spec.template.spec.containers[0].args) {
        if ($a -notlike '--metric-resolution=*') {
            $currentArgs.Add([string]$a)
        }
    }
    if (-not ($currentArgs -contains '--kubelet-insecure-tls')) {
        $currentArgs.Add('--kubelet-insecure-tls')
    }
    $currentArgs.Add('--metric-resolution=15s')

    $msPatchPath = Join-Path $env:TEMP ("ms-patch-" + [guid]::NewGuid().ToString('N') + '.json')
    $tempFiles.Add($msPatchPath)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $msPatchJson = ConvertTo-Json -InputObject @(
        [ordered]@{
            op    = 'replace'
            path  = '/spec/template/spec/containers/0/args'
            value = $currentArgs.ToArray()
        }
    ) -Depth 5
    [System.IO.File]::WriteAllText($msPatchPath, $msPatchJson, $utf8NoBom)

    $null = Invoke-Checked -Label 'patch metrics-server' -Command {
        & kubectl -n kube-system patch deploy metrics-server --type=json --patch-file $msPatchPath
    }
    $null = Invoke-Checked -Label 'wait metrics-server rollout' -Command {
        & kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s
    }

    $topOk = $false
    for ($i = 1; $i -le 18; $i++) {
        $topNodes = & kubectl top nodes 2>&1
        if ($LASTEXITCODE -eq 0) {
            $topOk = $true
            Write-Host "Metrics Server ready:`n$($topNodes -join "`n")"
            break
        }
        Start-Sleep -Seconds 5
    }
    if (-not $topOk) {
        throw 'Metrics Server did not begin serving node metrics within 90s.'
    }

    # 3. Install lean Argo CD and sync from GitHub main
    Write-Host '=== Step 3: Install Lean Argo CD & Sync From GitHub main ==='
    $nsYaml = & kubectl create namespace argocd --dry-run=client -o yaml
    $nsYaml | & kubectl apply -f - | Out-Null
    $null = Invoke-CheckedRetry -Label 'apply argocd manifest' -Command {
        & kubectl apply -n argocd --server-side --force-conflicts -f 'https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml'
    }

    foreach ($trimDep in @('argocd-dex-server', 'argocd-notifications-controller', 'argocd-applicationset-controller')) {
        $null = & kubectl -n argocd scale "deploy/$trimDep" --replicas=0 2>&1
    }

    foreach ($waitTarget in @('deploy/argocd-redis', 'deploy/argocd-repo-server', 'deploy/argocd-server', 'statefulset/argocd-application-controller')) {
        $null = Invoke-Checked -Label "wait $waitTarget" -Command {
            & kubectl -n argocd rollout status $waitTarget --timeout=240s
        }
    }

    $null = Invoke-CheckedRetry -Label 'apply Argo CD Application' -Command {
        & kubectl apply -f (Join-Path $repoRoot 'gitops\argocd\demo-api-application.yaml')
    }

    $synced = $false
    $appObj = $null
    for ($i = 1; $i -le 60; $i++) {
        $rawApp = & kubectl -n argocd get application liveops-demo-api -o json 2>$null
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($rawApp)) {
            $appObj = $rawApp | ConvertFrom-Json
            $syncStat = [string]$appObj.status.sync.status
            $healthStat = [string]$appObj.status.health.status
            $rev = [string]$appObj.status.sync.revision
            if ($syncStat -eq 'Synced' -and $healthStat -eq 'Healthy') {
                Write-Host "Argo CD Application Synced & Healthy (revision=$rev)"
                $synced = $true
                break
            }
            if (($i % 5) -eq 0) {
                Write-Host "  Waiting Argo CD sync... sync=$syncStat health=$healthStat"
            }
        }
        Start-Sleep -Seconds 3
    }
    if (-not $synced) {
        $diag = & kubectl -n argocd get application liveops-demo-api -o yaml 2>&1
        throw "Argo CD failed to reach Synced+Healthy within 180s:`n$diag"
    }

    $argocdSyncedRevision = [string]$appObj.status.sync.revision
    $depsJson = (& kubectl -n liveops get deploy -o json) | ConvertFrom-Json
    $deployName = [string]$depsJson.items[0].metadata.name
    $null = Invoke-Checked -Label "rollout $deployName" -Command {
        & kubectl -n liveops rollout status "deploy/$deployName" --timeout=180s
    }
    Write-Host "Live Deployment '$deployName' rolled out cleanly in namespace liveops."

    $healthProbe = Test-HttpEndpoint -Url 'http://127.0.0.1:18080/healthz'
    $versionProbe = Test-HttpEndpoint -Url 'http://127.0.0.1:18080/version'
    $checkoutProbe = Test-HttpEndpoint -Url 'http://127.0.0.1:18080/checkout' -Method 'POST' -Headers @{ 'Content-Type' = 'application/json' } -JsonBody '{"sku":"LIVEOPS-PASS-01","quantity":2}'
    if ($healthProbe.StatusCode -ne 200 -or $versionProbe.StatusCode -ne 200 -or $checkoutProbe.StatusCode -ne 200) {
        throw "Live kind HTTP verification failed: /healthz=$($healthProbe.StatusCode), /version=$($versionProbe.StatusCode), /checkout=$($checkoutProbe.StatusCode)"
    }
    if ($versionProbe.Json.runtime -ne 'kind-local' -or $checkoutProbe.Json.total_thb -ne 980) {
        throw "Unexpected demo-api payload on kind: runtime=$($versionProbe.Json.runtime) total_thb=$($checkoutProbe.Json.total_thb)"
    }
    Write-Host "Baseline NodePort probes passed: /healthz=200, /version runtime=$($versionProbe.Json.runtime), /checkout=200 total_thb=980"

    # 4. SRE Proof #1 — Pod Self-Healing
    Write-Host '=== Step 4: Pod Self-Healing Drill ==='
    $initialPods = ((& kubectl -n liveops get pods -o json) | ConvertFrom-Json).items
    $initialUids = @($initialPods | ForEach-Object { [string]$_.metadata.uid })
    $victimPod = [string]$initialPods[0].metadata.name
    $victimUid = [string]$initialPods[0].metadata.uid

    $podDeleteUtc = [DateTimeOffset]::UtcNow
    $null = Invoke-Checked -Label "delete victim pod $victimPod" -Command {
        & kubectl -n liveops delete pod $victimPod --wait=false
    }

    $podRecovered = $false
    $replacementPod = ''
    $replacementUid = ''
    $podRecoveredUtc = $null
    for ($i = 1; $i -le 90; $i++) {
        $podsNow = ((& kubectl -n liveops get pods -o json) | ConvertFrom-Json).items
        $readyActive = @($podsNow | Where-Object {
            $null -eq $_.metadata.deletionTimestamp -and
            $_.status.phase -eq 'Running' -and
            @($_.status.containerStatuses | Where-Object { $_.ready -eq $true }).Count -ge 1
        })
        $newOnes = @($readyActive | Where-Object { -not ($initialUids -contains [string]$_.metadata.uid) })
        if ($readyActive.Count -ge 2 -and $newOnes.Count -ge 1) {
            $podRecoveredUtc = [DateTimeOffset]::UtcNow
            $replacementPod = [string]$newOnes[0].metadata.name
            $replacementUid = [string]$newOnes[0].metadata.uid
            $podRecovered = $true
            break
        }
        Start-Sleep -Seconds 1
    }
    if (-not $podRecovered) {
        throw 'Pod self-healing did not restore 2 Ready pods with a replacement pod within 90s.'
    }
    $podRecoverySec = [Math]::Round(($podRecoveredUtc - $podDeleteUtc).TotalSeconds, 3)
    $postHealCheckout = Test-HttpEndpoint -Url 'http://127.0.0.1:18080/checkout' -Method 'POST' -Headers @{ 'Content-Type' = 'application/json' } -JsonBody '{"sku":"LIVEOPS-PASS-01","quantity":2}'
    if ($postHealCheckout.StatusCode -ne 200) {
        throw "Post-pod-heal /checkout failed with HTTP $($postHealCheckout.StatusCode)"
    }
    Write-Host "Pod Self-Heal Verified: deleted=$victimPod -> replacement=$replacementPod in ${podRecoverySec}s (checkout=200)"

    # 5. SRE Proof #2 — HPA Autoscaling under bounded k6 load
    Write-Host '=== Step 5: HPA Autoscaling Drill (k6 Bounded Load) ==='
    $baselineHpaText = (& kubectl -n liveops get hpa 2>&1) -join "`n"
    $baselineTopPods = (& kubectl -n liveops top pods 2>&1) -join "`n"
    $k6HpaScript = Get-Content -Raw (Join-Path $repoRoot 'tests\k6\k8s-hpa-load.js')

    $burst1 = Run-BoundedK6AndPoll -K6ScriptText $k6HpaScript -Rps 200 -DurationSec 55 -MaxVus 25 -Namespace 'liveops'
    $hpaRuns = New-Object System.Collections.Generic.List[object]
    $hpaRuns.Add([ordered]@{
        attempt     = 1
        k6_summary  = $burst1.K6Summary
        peak_cpu    = $burst1.PeakCpuPct
        peak_replicas = $burst1.PeakReplicas
        samples     = $burst1.HpaSamples
    })
    $selectedBurst = $burst1

    if ($burst1.PeakReplicas -le 2) {
        Write-Host 'Peak replicas stayed at 2 on first burst; running second bounded 250 RPS burst...'
        $burst2 = Run-BoundedK6AndPoll -K6ScriptText $k6HpaScript -Rps 250 -DurationSec 60 -MaxVus 30 -Namespace 'liveops'
        $hpaRuns.Add([ordered]@{
            attempt       = 2
            k6_summary    = $burst2.K6Summary
            peak_cpu      = $burst2.PeakCpuPct
            peak_replicas = $burst2.PeakReplicas
            samples       = $burst2.HpaSamples
        })
        $selectedBurst = $burst2
    }

    $postLoadHpaText = (& kubectl -n liveops get hpa 2>&1) -join "`n"
    $postLoadPodsText = (& kubectl -n liveops get pods -o wide 2>&1) -join "`n"
    $appAfterHpa = (& kubectl -n argocd get application liveops-demo-api -o json) | ConvertFrom-Json
    $syncStatusDuringHpa = [string]$appAfterHpa.status.sync.status
    Write-Host "HPA Peak Replicas=$($selectedBurst.PeakReplicas) | Peak CPU=$($selectedBurst.PeakCpuPct)% | ArgoCD Sync During HPA=$syncStatusDuringHpa"
    if ($selectedBurst.PeakReplicas -le 2) {
        throw "HPA did not scale above 2 replicas (PeakReplicas=$($selectedBurst.PeakReplicas), PeakCpuPct=$($selectedBurst.PeakCpuPct)%)."
    }

    # 6. SRE Proof #3 — GitOps Drift Detection & Argo CD Self-Heal
    Write-Host '=== Step 6: GitOps Drift Detection & Argo CD Automatic Self-Heal ==='
    $preDriftDep = (& kubectl -n liveops get deploy $deployName -o json) | ConvertFrom-Json
    $preDriftCpuLimit = [string]$preDriftDep.spec.template.spec.containers[0].resources.limits.cpu
    if ($preDriftCpuLimit -ne '150m') {
        throw "Expected baseline Git-owned resources.limits.cpu=150m before drift drill, got '$preDriftCpuLimit'."
    }

    $driftPatchPath = Join-Path $env:TEMP ("drift-patch-" + [guid]::NewGuid().ToString('N') + '.json')
    $tempFiles.Add($driftPatchPath)
    $driftPatchJson = '[{"op":"replace","path":"/spec/template/spec/containers/0/resources/limits/cpu","value":"250m"}]'
    [System.IO.File]::WriteAllText($driftPatchPath, $driftPatchJson, $utf8NoBom)

    $null = Invoke-Checked -Label 'inject manual kubectl drift' -Command {
        & kubectl -n liveops patch deploy $deployName --type=json --patch-file $driftPatchPath
    }
    $driftDetectedUtc = [DateTimeOffset]::UtcNow

    $patchedDep = (& kubectl -n liveops get deploy $deployName -o json) | ConvertFrom-Json
    $mutatedCpuLimit = [string]$patchedDep.spec.template.spec.containers[0].resources.limits.cpu
    if ($mutatedCpuLimit -ne '250m') {
        throw "Failed to verify injected drift resources.limits.cpu=250m on live Deployment (got '$mutatedCpuLimit')."
    }
    Write-Host "Injected out-of-band drift resources.limits.cpu (150m -> 250m) at $($driftDetectedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'))"

    Start-Sleep -Seconds 2
    $null = Invoke-Checked -Label 'trigger argocd hard refresh' -Command {
        & kubectl -n argocd annotate application liveops-demo-api argocd.argoproj.io/refresh=hard --overwrite
    }

    $observedOutOfSync = $false
    $selfHealed = $false
    $driftResolvedUtc = $null
    $lastSyncMsg = ''
    for ($i = 1; $i -le 60; $i++) {
        $depNow = (& kubectl -n liveops get deploy $deployName -o json) | ConvertFrom-Json
        $appNow = (& kubectl -n argocd get application liveops-demo-api -o json) | ConvertFrom-Json
        $syncNow = [string]$appNow.status.sync.status
        $healthNow = [string]$appNow.status.health.status
        if ($syncNow -eq 'OutOfSync') {
            $observedOutOfSync = $true
        }
        $cpuLimitNow = [string]$depNow.spec.template.spec.containers[0].resources.limits.cpu
        if ($cpuLimitNow -eq '150m' -and $syncNow -eq 'Synced' -and $healthNow -eq 'Healthy') {
            $driftResolvedUtc = [DateTimeOffset]::UtcNow
            if ($appNow.status.operationState) {
                $lastSyncMsg = [string]$appNow.status.operationState.message
            }
            $selfHealed = $true
            break
        }
        Start-Sleep -Seconds 2
    }
    if (-not $selfHealed) {
        $depYaml = (& kubectl -n liveops get deploy $deployName -o yaml 2>&1) -join "`n"
        $appYaml = (& kubectl -n argocd get application liveops-demo-api -o yaml 2>&1) -join "`n"
        throw "Argo CD did not revert resources.limits.cpu back to 150m within 120s.`nDeployment:`n$depYaml`nApplication:`n$appYaml"
    }
    $null = Invoke-Checked -Label "post-drift rollout $deployName" -Command {
        & kubectl -n liveops rollout status "deploy/$deployName" --timeout=120s
    }
    $selfHealSec = [Math]::Round(($driftResolvedUtc - $driftDetectedUtc).TotalSeconds, 3)
    Write-Host "GitOps Drift Self-Heal Verified (250m -> 150m) in ${selfHealSec}s (OutOfSyncObserved=$observedOutOfSync)"

    # Free Argo CD UI RAM inside 3.5 GB Docker VM if node memory > 70% before installing Prometheus+Grafana
    $topNodeLines = (& kubectl top nodes --no-headers 2>&1) -join "`n"
    Write-Host "Node usage before monitoring install: $topNodeLines"
    if ($topNodeLines -match '(\d+)%\s*$') {
        if ([int]$Matches[1] -ge 70) {
            Write-Host 'Node memory >= 70%; scaling down argocd-server after GitOps proof to keep 3.5 GB VM comfortable...'
            $null = & kubectl -n argocd scale deploy/argocd-server --replicas=0 2>&1
        }
    }

    # 7. SRE Proof #4 — Lightweight Prometheus & Grafana Observability
    Write-Host '=== Step 7: Install Lightweight Prometheus & Grafana & Query Metrics ==='
    $null = Invoke-Checked -Label 'helm repo add prometheus-community' -Command {
        & helm repo add prometheus-community 'https://prometheus-community.github.io/helm-charts' --force-update
    }
    $null = Invoke-Checked -Label 'helm repo add grafana' -Command {
        & helm repo add grafana 'https://grafana.github.io/helm-charts' --force-update
    }
    $null = Invoke-Checked -Label 'helm repo update' -Command {
        & helm repo update
    }

    $null = Invoke-Checked -Label 'helm install prometheus' -Command {
        & helm upgrade --install prometheus prometheus-community/prometheus `
            --namespace monitoring --create-namespace `
            -f (Join-Path $repoRoot 'gitops\monitoring\prometheus-values.yaml') `
            --wait --timeout 5m
    }
    $null = Invoke-Checked -Label 'helm install grafana' -Command {
        & helm upgrade --install grafana grafana/grafana `
            --namespace monitoring `
            -f (Join-Path $repoRoot 'gitops\monitoring\grafana-values.yaml') `
            --set 'adminUser=admin' `
            --set "adminPassword=$ephemeralGrafanaPass" `
            --wait --timeout 5m
    }

    Write-Host 'Monitoring pods status after Helm install:'
    (& kubectl -n monitoring get pods -o wide 2>&1) | ForEach-Object { Write-Host "  $_" }

    Write-Host 'Waiting for port-forward & Prometheus initial scrape...'

    $promSvc = (& kubectl -n monitoring get svc -l 'app.kubernetes.io/component=server' -o jsonpath='{.items[0].metadata.name}' 2>$null).Trim()
    if ([string]::IsNullOrWhiteSpace($promSvc)) { $promSvc = 'prometheus-server' }
    $grafSvc = (& kubectl -n monitoring get svc -l 'app.kubernetes.io/name=grafana' -o jsonpath='{.items[0].metadata.name}' 2>$null).Trim()
    if ([string]::IsNullOrWhiteSpace($grafSvc)) { $grafSvc = 'grafana' }
    Write-Host "Monitoring services: prom=$promSvc | grafana=$grafSvc"

    $pfProm = Start-Process -FilePath 'kubectl' -ArgumentList '-n', 'monitoring', 'port-forward', "svc/$promSvc", '19090:80' -PassThru -WindowStyle Hidden
    $pfGrafana = Start-Process -FilePath 'kubectl' -ArgumentList '-n', 'monitoring', 'port-forward', "svc/$grafSvc", '13000:80' -PassThru -WindowStyle Hidden

    $promTargetsUp = 0
    $promLiveOpsReplicas = 0
    $grafanaDbStatus = ''
    $grafanaDatasources = @()
    try {
        Start-Sleep -Seconds 5
        for ($poll = 1; $poll -le 15; $poll++) {
            if ($pfProm.HasExited) {
                Write-Host "  WARNING: Prometheus port-forward exited (code $($pfProm.ExitCode)); restarting..."
                $pfProm = Start-Process -FilePath 'kubectl' -ArgumentList '-n', 'monitoring', 'port-forward', "svc/$promSvc", '19090:80' -PassThru -WindowStyle Hidden
                Start-Sleep -Seconds 3
            }

            try {
                $upRes = Test-HttpEndpoint -Url 'http://127.0.0.1:19090/api/v1/query?query=count%28up%3D%3D1%29'
                if ($upRes.StatusCode -ne 200 -or $null -eq $upRes.Json -or $upRes.Json.status -ne 'success') {
                    $snippet = if ($upRes.RawBody) { $upRes.RawBody.Substring(0, [Math]::Min(160, $upRes.RawBody.Length)) } else { '' }
                    Write-Host "  Prom up unexpected response: HTTP $($upRes.StatusCode) body=$snippet"
                } else {
                    $upItems = @($upRes.Json.data.result)
                    if ($upItems.Count -gt 0 -and $null -ne $upItems[0]) {
                        $promTargetsUp = [int]$upItems[0].value[1]
                    }
                }
            } catch {
                Write-Host "  Prom up query error: $($_.Exception.Message)"
            }

            try {
                $repRes = Test-HttpEndpoint -Url 'http://127.0.0.1:19090/api/v1/query?query=kube_deployment_status_replicas%7Bnamespace%3D%22liveops%22%7D'
                if ($repRes.StatusCode -ne 200 -or $null -eq $repRes.Json -or $repRes.Json.status -ne 'success') {
                    $snippet = if ($repRes.RawBody) { $repRes.RawBody.Substring(0, [Math]::Min(160, $repRes.RawBody.Length)) } else { '' }
                    Write-Host "  Prom replicas unexpected response: HTTP $($repRes.StatusCode) body=$snippet"
                } else {
                    $repItems = @($repRes.Json.data.result)
                    if ($repItems.Count -gt 0 -and $null -ne $repItems[0]) {
                        $promLiveOpsReplicas = [int]$repItems[0].value[1]
                    }
                }
            } catch {
                Write-Host "  Prom replicas query error: $($_.Exception.Message)"
            }

            if ($promTargetsUp -gt 0 -and $promLiveOpsReplicas -ge 1) {
                break
            }
            Write-Host "  Waiting Prometheus scrape (#$poll/15): up_targets=$promTargetsUp, liveops_replicas=$promLiveOpsReplicas"
            Start-Sleep -Seconds 5
        }

        if ($pfGrafana.HasExited) {
            Write-Host "  WARNING: Grafana port-forward exited (code $($pfGrafana.ExitCode)); restarting..."
            $pfGrafana = Start-Process -FilePath 'kubectl' -ArgumentList '-n', 'monitoring', 'port-forward', "svc/$grafSvc", '13000:80' -PassThru -WindowStyle Hidden
            Start-Sleep -Seconds 3
        }

        $grafHealth = Test-HttpEndpoint -Url 'http://127.0.0.1:13000/api/health'
        if ($grafHealth.StatusCode -eq 200 -and $grafHealth.Json) {
            $grafanaDbStatus = [string]$grafHealth.Json.database
        }

        $basicToken = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("admin:$ephemeralGrafanaPass"))
        $grafDs = Test-HttpEndpoint -Url 'http://127.0.0.1:13000/api/datasources' -Headers @{ 'Authorization' = "Basic $basicToken" }
        if ($grafDs.StatusCode -eq 200 -and $grafDs.Json) {
            $grafanaDatasources = @(@($grafDs.Json) | ForEach-Object { [string]$_.name + ':' + [string]$_.type })
        }

        if ($promTargetsUp -le 0 -or $promLiveOpsReplicas -lt 1 -or $grafanaDbStatus -ne 'ok' -or $grafanaDatasources.Count -eq 0) {
            Write-Host '--- Monitoring Failure Diagnostics ---'
            (& kubectl -n monitoring get pods -o wide 2>&1) | ForEach-Object { Write-Host "  $_" }
            Write-Host '--- prometheus-server logs (tail 40) ---'
            (& kubectl -n monitoring logs deploy/prometheus-server -c prometheus-server --tail=40 2>&1) | ForEach-Object { Write-Host "  $_" }
            Write-Host '--- prometheus-server describe pod (tail 30) ---'
            ((& kubectl -n monitoring describe pod -l 'app.kubernetes.io/component=server' 2>&1) | Select-Object -Last 30) | ForEach-Object { Write-Host "  $_" }
            throw "Observability check failed: promTargetsUp=$promTargetsUp, promLiveOpsReplicas=$promLiveOpsReplicas, grafanaDb=$grafanaDbStatus, datasources=$($grafanaDatasources -join ',')"
        }
        Write-Host "Prometheus & Grafana Verified: up_targets=$promTargetsUp, kube_deployment_status_replicas(liveops)=$promLiveOpsReplicas, grafana_db=$grafanaDbStatus, datasources=$($grafanaDatasources -join ',')"
    } finally {
        if ($pfProm -and -not $pfProm.HasExited) { Stop-Process -Id $pfProm.Id -Force -ErrorAction SilentlyContinue }
        if ($pfGrafana -and -not $pfGrafana.HasExited) { Stop-Process -Id $pfGrafana.Id -Force -ErrorAction SilentlyContinue }
    }

    # Capture cluster snapshot before teardown
    $nsListText = (& kubectl get pods -A -o wide 2>&1) -join "`n"
    $endUtc = [DateTimeOffset]::UtcNow

    # 8. Save sanitized evidence BEFORE/ALONG teardown
    $summaryObj = [ordered]@{
        run_id          = $RunId
        environment     = 'local-kind'
        cluster_name    = $ClusterName
        commit          = $gitCommit
        utc_window      = [ordered]@{
            start_utc = $sessionStartUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
            end_utc   = $endUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
        }
        aws_spend_thb   = 0
        image           = [ordered]@{
            tag = 'liveops-demo-api:v1.0.0-stable'
            id  = $imageId
        }
        gitops          = [ordered]@{
            repo_url          = 'https://github.com/MawinSkalet/LiveOps-Sandbox.git'
            path              = 'gitops/apps/demo-api'
            synced_revision   = $argocdSyncedRevision
            sync_status       = 'Synced'
            health_status     = 'Healthy'
            sync_during_hpa   = $syncStatusDuringHpa
            drift_event       = [ordered]@{
                detected_utc       = $driftDetectedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
                resolved_utc       = $driftResolvedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
                self_heal_seconds  = $selfHealSec
                out_of_sync_seen   = $observedOutOfSync
                mutation           = 'resources.limits.cpu mutated 150m -> 250m via kubectl patch'
                operation_message  = $lastSyncMsg
                reason             = 'Manual out-of-band Deployment CPU limit mutation (150m -> 250m) reverted automatically to 150m by Argo CD selfHeal=true'
            }
        }
        pod_recovery    = [ordered]@{
            victim_pod           = $victimPod
            victim_uid           = $victimUid
            replacement_pod      = $replacementPod
            replacement_uid      = $replacementUid
            deleted_utc          = $podDeleteUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            recovered_utc        = $podRecoveredUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
            recovery_seconds     = $podRecoverySec
            post_heal_checkout   = 200
        }
        hpa_scaling     = [ordered]@{
            min_replicas        = 2
            max_replicas        = 4
            target_cpu_pct      = 50
            observed_peak_cpu_pct = $selectedBurst.PeakCpuPct
            observed_peak_replicas = $selectedBurst.PeakReplicas
            k6_load_summary     = $selectedBurst.K6Summary
            attempts            = $hpaRuns
        }
        monitoring      = [ordered]@{
            prometheus_up_targets             = $promTargetsUp
            prometheus_liveops_deploy_replicas = $promLiveOpsReplicas
            grafana_database_status           = $grafanaDbStatus
            grafana_datasources               = $grafanaDatasources
        }
        kind_teardown   = if ($KeepCluster) { 'kept_by_flag' } else { 'pending_cleanup' }
    }

    $hpaLogText = @(
        "=== LiveOps Sandbox Phase 2A Pod Self-Healing & HPA Autoscaling Proof ==="
        "RunId: $RunId | Commit: $gitCommit | Environment: local-kind ($ClusterName)"
        "Image: liveops-demo-api:v1.0.0-stable ($imageId)"
        ""
        "--- Baseline NodePort Probes ---"
        "/healthz -> HTTP $($healthProbe.StatusCode)"
        "/version -> HTTP $($versionProbe.StatusCode) ($($versionProbe.RawBody.Trim()))"
        "/checkout -> HTTP $($checkoutProbe.StatusCode) (total_thb=$($checkoutProbe.Json.total_thb))"
        ""
        "--- Pod Self-Healing ---"
        "Deleted Pod:     $victimPod ($victimUid) at $($podDeleteUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
        "Replacement Pod: $replacementPod ($replacementUid) at $($podRecoveredUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))"
        "Measured Recovery: ${podRecoverySec}s | Post-Heal POST /checkout -> HTTP $($postHealCheckout.StatusCode)"
        ""
        "--- Baseline HPA & Top Pods ---"
        $baselineHpaText
        $baselineTopPods
        ""
        "--- Post-Load HPA & Pods ---"
        $postLoadHpaText
        $postLoadPodsText
        ""
        "--- k6 Load Output ---"
        $selectedBurst.K6Text
    ) -join "`n"

    $driftLogText = @(
        "=== LiveOps Sandbox Phase 2A Argo CD Drift Self-Heal & Observability Proof ==="
        "RunId: $RunId | Commit: $gitCommit | Argo CD Synced Revision: $argocdSyncedRevision"
        "Drift Injected UTC: $($driftDetectedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')) (resources.limits.cpu 150m -> 250m via kubectl patch)"
        "Drift Resolved UTC: $($driftResolvedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')) (self_heal_seconds=${selfHealSec}s, OutOfSyncSeen=$observedOutOfSync)"
        "Operation Message: $lastSyncMsg"
        ""
        "--- Prometheus & Grafana Verification ---"
        "Prometheus up targets (count(up==1)): $promTargetsUp"
        "Prometheus kube_deployment_status_replicas{namespace='liveops'}: $promLiveOpsReplicas"
        "Grafana /api/health database: $grafanaDbStatus"
        "Grafana datasources: $($grafanaDatasources -join ', ')"
        ""
        "--- Cluster Pods Snapshot (Before Cleanup) ---"
        $nsListText
    ) -join "`n"
} finally {
    foreach ($tf in $tempFiles) {
        Remove-Item -Path $tf -Force -ErrorAction SilentlyContinue
    }
    if (-not $KeepCluster) {
        Write-Host '=== Step 8: Deleting Local kind Cluster ==='
        $null = & kind delete cluster --name $ClusterName 2>&1
        $clustersLeft = @((& kind get clusters 2>&1) | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ -ne '' -and $_ -ne 'No kind clusters found.' })
        if ($clustersLeft.Count -eq 0) {
            $kindDeletedCleanly = $true
            Write-Host 'Verified Clean: 0 kind clusters running.'
        } else {
            Write-Host "WARNING: Remaining kind clusters: $($clustersLeft -join ', ')"
        }
    }
}

if ($summaryObj) {
    $null = New-Item -ItemType Directory -Path $evidenceDir -Force
    $summaryObj.kind_teardown = if ($KeepCluster) { 'kept_by_flag' } elseif ($kindDeletedCleanly) { 'verified_clean' } else { 'incomplete' }
    $summaryJson = ($summaryObj | ConvertTo-Json -Depth 8)

    # Redaction check
    foreach ($blob in @($summaryJson, $hpaLogText, $driftLogText)) {
        if ($blob.Contains($ephemeralGrafanaPass)) {
            throw 'Redaction self-audit failed: ephemeral Grafana password leaked.'
        }
        if ($blob -match 'eyJ[A-Za-z0-9_-]{10,}') {
            throw 'Redaction self-audit failed: JWT pattern detected.'
        }
        if ($blob -match '\b(?!000000000000)\d{12}\b' -and $blob -match 'arn:aws:') {
            throw 'Redaction self-audit failed: raw AWS account ID detected.'
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $summaryPath = Join-Path $evidenceDir 'summary.json'
    $hpaPath = Join-Path $evidenceDir 'k8s-hpa-and-pod-recovery.txt'
    $driftPath = Join-Path $evidenceDir 'gitops-drift-proof.txt'

    [System.IO.File]::WriteAllText($summaryPath, ($summaryJson -replace "`r`n", "`n") + "`n", $utf8NoBom)
    [System.IO.File]::WriteAllText($hpaPath, ($hpaLogText -replace "`r`n", "`n") + "`n", $utf8NoBom)
    [System.IO.File]::WriteAllText($driftPath, ($driftLogText -replace "`r`n", "`n") + "`n", $utf8NoBom)

    Write-Host '=== Phase 2A Local kind Rehearsal Complete & Sanitized Evidence Saved ==='
    Write-Host "Summary: $summaryPath"
    Write-Host "HPA Log: $hpaPath"
    Write-Host "GitOps:  $driftPath"
}
