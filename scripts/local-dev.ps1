param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('up', 'smoke', 'down', 'k6-version', 'test-api', 'test-control', 'digests', 'dashboard-test', 'dashboard-dev', 'tf-validate', 'rehearsal')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ComposeFile = Join-Path $RepoRoot 'docker-compose.local.yml'
$DemoApiDir = Join-Path $RepoRoot 'apps\demo-api'
$ControlApiDir = Join-Path $RepoRoot 'apps\control-api'
$DashboardDir = Join-Path $RepoRoot 'apps\dashboard'
$K6SmokeScript = Join-Path $RepoRoot 'tests\k6\smoke.js'

function Wait-ReadyEndpoint {
    param(
        [string]$Url,
        [int]$TimeoutSeconds = 15
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 2
            if ($resp.StatusCode -eq 200) {
                Write-Host "Ready: $Url (HTTP 200)"
                return $true
            }
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }
    Write-Host "ERROR: Timed out waiting for $Url"
    return $false
}

switch ($Action) {
    'k6-version' {
        docker run --rm grafana/k6:latest version
        exit $LASTEXITCODE
    }
    'test-api' {
        if (-not (Test-Path (Join-Path $DemoApiDir 'go.mod'))) {
            Write-Output 'Phase 0 notice: apps/demo-api/go.mod is not present yet.'
            exit 1
        }
        $goCmd = Get-Command go -ErrorAction SilentlyContinue
        if ($goCmd) {
            Push-Location $DemoApiDir
            try {
                go test -v ./...
                exit $LASTEXITCODE
            } finally {
                Pop-Location
            }
        }
        Write-Output 'Host go not found; running go test inside golang:1.27.5-alpine container...'
        docker run --rm -v "${DemoApiDir}:/src" -w /src golang:1.27.5-alpine go test -v ./...
        exit $LASTEXITCODE
    }
    'test-control' {
        if (-not (Test-Path (Join-Path $ControlApiDir 'go.mod'))) {
            Write-Output 'apps/control-api/go.mod not found.'
            exit 1
        }
        $goCmd = Get-Command go -ErrorAction SilentlyContinue
        if ($goCmd) {
            Push-Location $ControlApiDir
            try {
                go test -v ./...
                exit $LASTEXITCODE
            } finally {
                Pop-Location
            }
        }
        Write-Output 'Host go not found; running go test inside golang:1.27.5-alpine container...'
        docker run --rm -v "${ControlApiDir}:/src" -w /src golang:1.27.5-alpine go test -v ./...
        exit $LASTEXITCODE
    }
    'tf-validate' {
        $roots = @('infra\00-bootstrap', 'infra\01-foundation', 'infra\02-eks-arena')
        foreach ($rel in $roots) {
            $dir = Join-Path $RepoRoot $rel
            Write-Output "Checking Terraform root: $rel"
            terraform "-chdir=$dir" fmt -check -recursive
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            terraform "-chdir=$dir" init -backend=false -input=false
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            terraform "-chdir=$dir" validate
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        }
        exit 0
    }
    'rehearsal' {
        $controlUrl = if ($env:CONTROL_API_URL) { $env:CONTROL_API_URL } else { 'http://localhost:8083' }
        $bearer = if ($env:OPERATOR_BEARER_TOKEN) { $env:OPERATOR_BEARER_TOKEN } else { 'local-dev-control-token' }

        function Invoke-ControlProbe {
            param([string]$Method, [string]$Path, [string]$Body, [hashtable]$Headers)
            try {
                $resp = Invoke-WebRequest -Uri "$controlUrl$Path" -Method $Method -Body $Body -Headers $Headers -ContentType 'application/json' -UseBasicParsing
                return [PSCustomObject]@{ Status = [int]$resp.StatusCode; Content = $resp.Content }
            } catch [System.Net.WebException] {
                $httpResp = $_.Exception.Response
                $code = [int]$httpResp.StatusCode
                $reader = New-Object System.IO.StreamReader($httpResp.GetResponseStream())
                $txt = $reader.ReadToEnd()
                return [PSCustomObject]@{ Status = $code; Content = $txt }
            }
        }

        $authHeaders = @{ 'Authorization' = "Bearer $bearer"; 'X-Operator-Role' = 'operator' }
        $startBody = '{"rps":20,"duration_sec":90,"max_vus":10,"retries":0}'

        $p1 = Invoke-ControlProbe -Method 'POST' -Path '/control/traffic' -Body '{"candidate_pct":10}' -Headers @{}
        Write-Output "1. Anonymous /control/traffic -> HTTP $($p1.Status)"
        if ($p1.Status -ne 401) { exit 1 }

        $p2 = Invoke-ControlProbe -Method 'POST' -Path '/control/load-test/start' -Body $startBody -Headers $authHeaders
        Write-Output "2. Authorized /control/load-test/start -> HTTP $($p2.Status)"
        if ($p2.Status -ne 202) { exit 1 }

        $p3 = Invoke-ControlProbe -Method 'POST' -Path '/control/load-test/start' -Body $startBody -Headers $authHeaders
        Write-Output "3. Duplicate /control/load-test/start while active -> HTTP $($p3.Status)"
        if ($p3.Status -ne 409) { exit 1 }

        $p4 = Invoke-ControlProbe -Method 'POST' -Path '/control/rollback' -Body '{}' -Headers $authHeaders
        Write-Output "4. Authorized /control/rollback while active -> HTTP $($p4.Status)"
        if ($p4.Status -ne 200) { exit 1 }

        $p5 = Invoke-ControlProbe -Method 'POST' -Path '/control/load-test/stop' -Body '{}' -Headers $authHeaders
        Write-Output "5. Emergency /control/load-test/stop -> HTTP $($p5.Status)"
        if ($p5.Status -ne 200) { exit 1 }

        $p6 = Invoke-ControlProbe -Method 'POST' -Path '/control/load-test/start' -Body $startBody -Headers $authHeaders
        Write-Output "6. Restart during 5m cooldown -> HTTP $($p6.Status)"
        if ($p6.Status -ne 429) { exit 1 }

        Write-Output 'Control-plane offline rehearsal: ALL 6 CHECKS PASSED.'
        exit 0
    }
    'digests' {
        $images = @('liveops-demo-api:v1.0.0-stable', 'liveops-demo-api:v1.1.0-candidate')
        foreach ($img in $images) {
            docker image inspect $img --format '{{index .RepoTags 0}} | ID={{.Id}} | Arch={{.Os}}/{{.Architecture}}'
            if ($LASTEXITCODE -ne 0) {
                exit $LASTEXITCODE
            }
        }
        exit 0
    }
    'up' {
        if (-not (Test-Path $ComposeFile)) {
            Write-Output 'Phase 0 notice: docker-compose.local.yml is added in Phase 1A when apps/demo-api is implemented.'
            exit 0
        }
        if (-not $env:GIT_COMMIT) {
            $sha = (git -C $RepoRoot rev-parse --short HEAD 2>$null)
            if ($LASTEXITCODE -eq 0 -and $sha) {
                $env:GIT_COMMIT = $sha.Trim()
            } else {
                $env:GIT_COMMIT = 'dev-local'
            }
        }
        docker compose -f $ComposeFile up --build -d
        if ($LASTEXITCODE -ne 0) {
            exit $LASTEXITCODE
        }
        $stablePort = if ($env:DEMO_API_STABLE_PORT) { $env:DEMO_API_STABLE_PORT } else { '8081' }
        $candidatePort = if ($env:DEMO_API_CANDIDATE_PORT) { $env:DEMO_API_CANDIDATE_PORT } else { '8082' }
        $controlPort = if ($env:CONTROL_API_PORT) { $env:CONTROL_API_PORT } else { '8083' }
        $ok1 = Wait-ReadyEndpoint -Url "http://localhost:$stablePort/readyz" -TimeoutSeconds 15
        $ok2 = Wait-ReadyEndpoint -Url "http://localhost:$candidatePort/readyz" -TimeoutSeconds 15
        $ok3 = Wait-ReadyEndpoint -Url "http://localhost:$controlPort/healthz" -TimeoutSeconds 15
        if (-not ($ok1 -and $ok2 -and $ok3)) {
            exit 1
        }
        exit 0
    }
    'smoke' {
        if (-not (Test-Path $K6SmokeScript)) {
            Write-Output 'Phase 0 notice: tests/k6/smoke.js is added in Phase 1A once both demo-api containers are available.'
            exit 0
        }
        $stableUrl = if ($env:SMOKE_STABLE_URL) { $env:SMOKE_STABLE_URL } else { 'http://host.docker.internal:8081' }
        $candidateUrl = if ($env:SMOKE_CANDIDATE_URL) { $env:SMOKE_CANDIDATE_URL } else { 'http://host.docker.internal:8082' }
        $opToken = if ($env:OPERATOR_TEST_TOKEN) { $env:OPERATOR_TEST_TOKEN } else { 'local-dev-operator-token' }
        $scriptBody = Get-Content -LiteralPath $K6SmokeScript -Raw

        Write-Output "Running k6 smoke against stable: $stableUrl"
        $scriptBody | docker run --rm -i -e "BASE_URL=$stableUrl" -e "OPERATOR_TEST_TOKEN=$opToken" grafana/k6:latest run -
        if ($LASTEXITCODE -ne 0) {
            exit $LASTEXITCODE
        }

        Write-Output "Running k6 smoke against candidate: $candidateUrl"
        $scriptBody | docker run --rm -i -e "BASE_URL=$candidateUrl" -e "OPERATOR_TEST_TOKEN=$opToken" grafana/k6:latest run -
        exit $LASTEXITCODE
    }
    'down' {
        if (-not (Test-Path $ComposeFile)) {
            Write-Output 'Phase 0 notice: No local compose stack exists yet (added in Phase 1A).'
            exit 0
        }
        docker compose -f $ComposeFile down --remove-orphans
        exit $LASTEXITCODE
    }
    'dashboard-test' {
        if (-not (Test-Path (Join-Path $DashboardDir 'package.json'))) {
            Write-Output 'apps/dashboard/package.json not found.'
            exit 1
        }
        Push-Location $DashboardDir
        try {
            npm run typecheck
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            npm test
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            npm run build
            exit $LASTEXITCODE
        } finally {
            Pop-Location
        }
    }
    'dashboard-dev' {
        if (-not (Test-Path (Join-Path $DashboardDir 'package.json'))) {
            Write-Output 'apps/dashboard/package.json not found.'
            exit 1
        }
        Push-Location $DashboardDir
        try {
            npm run dev
            exit $LASTEXITCODE
        } finally {
            Pop-Location
        }
    }
}
