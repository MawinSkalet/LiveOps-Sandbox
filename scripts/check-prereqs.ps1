# Checks local workstation prerequisites for LiveOps Sandbox (Phase 0 / 1A-1C required tools and deferred cloud/k8s tools).
$ErrorActionPreference = 'Continue'

$results = New-Object System.Collections.Generic.List[object]
$missingRequired = New-Object System.Collections.Generic.List[string]

function Add-CheckResult {
    param(
        [string]$Tool,
        [string]$Requirement,
        [string]$Status,
        [string]$Details
    )
    $results.Add([PSCustomObject]@{
        Tool        = $Tool
        Requirement = $Requirement
        Status      = $Status
        Details     = $Details
    })
}

function Invoke-CommandLine {
    param(
        [scriptblock]$Command
    )
    $output = & $Command 2>&1
    $exitCode = $LASTEXITCODE
    $firstLine = ''
    if ($null -ne $output) {
        $lines = @($output | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ -ne '' })
        if ($lines.Count -gt 0) {
            $firstLine = $lines[0]
        }
    }
    return [PSCustomObject]@{
        ExitCode  = $exitCode
        FirstLine = $firstLine
        AllOutput = $output
    }
}

function Check-CliTool {
    param(
        [string]$Name,
        [string]$Requirement,
        [scriptblock]$VersionCommand,
        [bool]$IsRequired = $true,
        [string]$MissingHint = 'Not found on PATH'
    )

    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) {
        if ($IsRequired) {
            Add-CheckResult -Tool $Name -Requirement $Requirement -Status 'MISSING' -Details $MissingHint
            $missingRequired.Add($Name)
        } else {
            Add-CheckResult -Tool $Name -Requirement $Requirement -Status 'DEFERRED' -Details $MissingHint
        }
        return $false
    }

    $res = Invoke-CommandLine -Command $VersionCommand
    if ($res.ExitCode -eq 0 -and $res.FirstLine -ne '') {
        Add-CheckResult -Tool $Name -Requirement $Requirement -Status 'PASS' -Details $res.FirstLine
        return $true
    }

    if ($IsRequired) {
        $detail = if ($res.FirstLine -ne '') { $res.FirstLine } else { "Exited with code $($res.ExitCode)" }
        Add-CheckResult -Tool $Name -Requirement $Requirement -Status 'FAIL' -Details $detail
        $missingRequired.Add($Name)
    } else {
        Add-CheckResult -Tool $Name -Requirement $Requirement -Status 'WARN' -Details "Command failed ($($res.ExitCode))"
    }
    return $false
}

# Required for Phase 0 / 1A-1C
Check-CliTool -Name 'git' -Requirement 'Required (Phase 0+)' -VersionCommand { git --version } | Out-Null

$dockerPresent = Check-CliTool -Name 'docker' -Requirement 'Required (Phase 0+)' -VersionCommand { docker --version }
if ($dockerPresent) {
    $daemonRes = Invoke-CommandLine -Command { docker info --format '{{.ServerVersion}}' }
    if ($daemonRes.ExitCode -eq 0 -and $daemonRes.FirstLine -ne '') {
        Add-CheckResult -Tool 'docker-daemon' -Requirement 'Required (Phase 0+)' -Status 'PASS' -Details "Server $($daemonRes.FirstLine)"
    } else {
        Add-CheckResult -Tool 'docker-daemon' -Requirement 'Required (Phase 0+)' -Status 'FAIL' -Details 'Docker Engine is not reachable (start Docker Desktop)'
        $missingRequired.Add('docker-daemon')
    }

    $composeRes = Invoke-CommandLine -Command { docker compose version }
    if ($composeRes.ExitCode -eq 0 -and $composeRes.FirstLine -ne '') {
        Add-CheckResult -Tool 'docker-compose' -Requirement 'Required (Phase 1A+)' -Status 'PASS' -Details $composeRes.FirstLine
    } else {
        Add-CheckResult -Tool 'docker-compose' -Requirement 'Required (Phase 1A+)' -Status 'FAIL' -Details 'docker compose plugin unavailable'
        $missingRequired.Add('docker-compose')
    }

    $k6Inspect = Invoke-CommandLine -Command { docker image inspect grafana/k6:latest --format '{{.Id}}' }
    if ($k6Inspect.ExitCode -eq 0) {
        $k6Run = Invoke-CommandLine -Command { docker run --rm grafana/k6:latest version }
        if ($k6Run.ExitCode -eq 0 -and $k6Run.FirstLine -ne '') {
            Add-CheckResult -Tool 'k6-container' -Requirement 'Required (Phase 0+)' -Status 'PASS' -Details $k6Run.FirstLine
        } else {
            Add-CheckResult -Tool 'k6-container' -Requirement 'Required (Phase 0+)' -Status 'FAIL' -Details 'grafana/k6:latest failed to run'
            $missingRequired.Add('k6-container')
        }
    } else {
        Add-CheckResult -Tool 'k6-container' -Requirement 'Required (Phase 0+)' -Status 'MISSING' -Details 'Pull with: docker pull grafana/k6:latest'
        $missingRequired.Add('k6-container')
    }
} else {
    Add-CheckResult -Tool 'docker-daemon' -Requirement 'Required (Phase 0+)' -Status 'SKIP' -Details 'Docker CLI missing'
    Add-CheckResult -Tool 'docker-compose' -Requirement 'Required (Phase 1A+)' -Status 'SKIP' -Details 'Docker CLI missing'
    Add-CheckResult -Tool 'k6-container' -Requirement 'Required (Phase 0+)' -Status 'SKIP' -Details 'Docker CLI missing'
    $missingRequired.Add('docker-daemon')
    $missingRequired.Add('docker-compose')
    $missingRequired.Add('k6-container')
}

Check-CliTool -Name 'go' -Requirement 'Required (Phase 1A+)' -VersionCommand { go version } -MissingHint 'Install via Admin terminal: winget install --id GoLang.Go --exact' | Out-Null
Check-CliTool -Name 'node' -Requirement 'Required (Phase 1B+)' -VersionCommand { node --version } | Out-Null

# npm on Windows can be npm.ps1; invoke via Get-Command safely
$npmCmd = Get-Command npm -ErrorAction SilentlyContinue
if ($npmCmd) {
    $npmRes = Invoke-CommandLine -Command { npm --version }
    if ($npmRes.ExitCode -eq 0 -and $npmRes.FirstLine -ne '') {
        Add-CheckResult -Tool 'npm' -Requirement 'Required (Phase 1B+)' -Status 'PASS' -Details "v$($npmRes.FirstLine)"
    } else {
        Add-CheckResult -Tool 'npm' -Requirement 'Required (Phase 1B+)' -Status 'FAIL' -Details 'npm --version failed'
        $missingRequired.Add('npm')
    }
} else {
    Add-CheckResult -Tool 'npm' -Requirement 'Required (Phase 1B+)' -Status 'MISSING' -Details 'Not found on PATH'
    $missingRequired.Add('npm')
}

Check-CliTool -Name 'terraform' -Requirement 'Required (Phase 1C+)' -VersionCommand { terraform version } | Out-Null

# Deferred tools (do not fail Phase 0 check)
Check-CliTool -Name 'aws' -Requirement 'Deferred (Phase 1D)' -VersionCommand { aws --version } -IsRequired $false -MissingHint 'Install before Phase 1D AWS session' | Out-Null
Check-CliTool -Name 'kubectl' -Requirement 'Deferred (Phase 2A)' -VersionCommand { kubectl version --client } -IsRequired $false -MissingHint 'Install before Phase 2A Kubernetes' | Out-Null
Check-CliTool -Name 'kind' -Requirement 'Deferred (Phase 2A)' -VersionCommand { kind version } -IsRequired $false -MissingHint 'Install before Phase 2A local kind' | Out-Null
Check-CliTool -Name 'helm' -Requirement 'Deferred (Phase 2A)' -VersionCommand { helm version --short } -IsRequired $false -MissingHint 'Install before Phase 2A Helm' | Out-Null

Write-Output ''
Write-Output 'LiveOps Sandbox - Local Prerequisites Check'
Write-Output '============================================'
$results | Format-Table -AutoSize | Out-String | Write-Output

if ($missingRequired.Count -gt 0) {
    Write-Output ("Result: INCOMPLETE - missing/failed required tools: " + ($missingRequired -join ', '))
    if ($missingRequired -contains 'go') {
        Write-Output ''
        Write-Output 'Action required before Phase 1A:'
        Write-Output '  Install Go in an Administrator PowerShell terminal:'
        Write-Output '    winget install --id GoLang.Go --exact'
        Write-Output '  Or download the Windows installer from: https://go.dev/dl/'
        Write-Output '  Then reopen your terminal and re-run: make check-prereqs'
    }
    exit 1
}

Write-Output 'Result: PASS - all Phase 0 and Phase 1A-1C local prerequisites are ready.'
exit 0
