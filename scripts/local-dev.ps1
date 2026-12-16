param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('up', 'smoke', 'down', 'k6-version', 'test-api', 'digests', 'dashboard-test', 'dashboard-dev')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ComposeFile = Join-Path $RepoRoot 'docker-compose.local.yml'
$DemoApiDir = Join-Path $RepoRoot 'apps\demo-api'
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
        $ok1 = Wait-ReadyEndpoint -Url "http://localhost:$stablePort/readyz" -TimeoutSeconds 15
        $ok2 = Wait-ReadyEndpoint -Url "http://localhost:$candidatePort/readyz" -TimeoutSeconds 15
        if (-not ($ok1 -and $ok2)) {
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
