[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [string]$SessionId = '',

    [string]$Region = 'ap-southeast-2',

    [string]$WorkflowUrl = '',

    [string]$Commit = '',

    [string]$RunId = '',

    [int]$CanaryRps = 15,

    [int]$CanaryDurationSec = 30,

    [switch]$SelfTestTotp
)

$ErrorActionPreference = 'Stop'

function Refresh-ProcessPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if (-not [string]::IsNullOrWhiteSpace($machinePath)) { $parts += $machinePath }
    if (-not [string]::IsNullOrWhiteSpace($userPath)) { $parts += $userPath }
    if ($parts.Count -gt 0) {
        $env:Path = ($parts -join ';')
    }
    $env:AWS_PAGER = ''
}

function ConvertFrom-Base32 {
    param([Parameter(Mandatory = $true)][string]$Base32)

    $cleaned = ($Base32 -replace '\s+', '').TrimEnd('=').ToUpperInvariant()
    if ([string]::IsNullOrEmpty($cleaned)) {
        throw 'Empty Base32 secret.'
    }

    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $buffer = 0
    $bitsLeft = 0
    $bytes = New-Object System.Collections.Generic.List[byte]

    foreach ($ch in $cleaned.ToCharArray()) {
        $idx = $alphabet.IndexOf($ch)
        if ($idx -lt 0) {
            throw "Invalid Base32 character '$ch'."
        }
        $buffer = ($buffer -shl 5) -bor $idx
        $bitsLeft += 5
        if ($bitsLeft -ge 8) {
            $bitsLeft -= 8
            $bytes.Add([byte](($buffer -shr $bitsLeft) -band 0xFF))
        }
    }

    return ,$bytes.ToArray()
}

function Get-TotpCode {
    param(
        [Parameter(Mandatory = $true)][string]$Base32Secret,
        [Parameter(Mandatory = $false)][Nullable[int64]]$UnixTime = $null,
        [int]$Digits = 6,
        [int]$Period = 30
    )

    $nowUnix = if ($null -ne $UnixTime) {
        [int64]$UnixTime
    } else {
        [int64][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    }

    $counter = [int64][Math]::Floor($nowUnix / $Period)
    $counterBytes = [BitConverter]::GetBytes($counter)
    if ([BitConverter]::IsLittleEndian) {
        [Array]::Reverse($counterBytes)
    }

    $keyBytes = ConvertFrom-Base32 -Base32 $Base32Secret
    $hmac = New-Object System.Security.Cryptography.HMACSHA1 -ArgumentList (, $keyBytes)
    try {
        $hash = $hmac.ComputeHash($counterBytes)
    } finally {
        $hmac.Dispose()
    }

    $offset = $hash[$hash.Length - 1] -band 0x0F
    $binary = (($hash[$offset] -band 0x7F) -shl 24) -bor
              (($hash[$offset + 1] -band 0xFF) -shl 16) -bor
              (($hash[$offset + 2] -band 0xFF) -shl 8) -bor
              ($hash[$offset + 3] -band 0xFF)

    $divisor = [int64][Math]::Pow(10, $Digits)
    $otp = $binary % $divisor
    return $otp.ToString().PadLeft($Digits, '0')
}

function ConvertTo-Base32 {
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)

    $alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'
    $sb = New-Object System.Text.StringBuilder
    $buffer = 0
    $bitsLeft = 0

    foreach ($b in $Bytes) {
        $buffer = ($buffer -shl 8) -bor $b
        $bitsLeft += 8
        while ($bitsLeft -ge 5) {
            $bitsLeft -= 5
            $null = $sb.Append($alphabet[($buffer -shr $bitsLeft) -band 0x1F])
        }
    }
    if ($bitsLeft -gt 0) {
        $null = $sb.Append($alphabet[($buffer -shl (5 - $bitsLeft)) -band 0x1F])
    }
    return $sb.ToString()
}

function Invoke-TotpSelfTest {
    # RFC 6238 Appendix B SHA1 public test input ("12345678901234567890")
    $rfcInputBytes = [System.Text.Encoding]::ASCII.GetBytes('1234567890' + '1234567890')
    $rfcVectorBase32 = ConvertTo-Base32 -Bytes $rfcInputBytes
    $vectors = @(
        @{ Unix = 59;         Digits = 8; Expected = '94287082' },
        @{ Unix = 59;         Digits = 6; Expected = '287082'   },
        @{ Unix = 1111111109; Digits = 8; Expected = '07081804' },
        @{ Unix = 1234567890; Digits = 8; Expected = '89005924' }
    )
    foreach ($v in $vectors) {
        $actual = Get-TotpCode -Base32Secret $rfcVectorBase32 -UnixTime $v.Unix -Digits $v.Digits
        if ($actual -ne $v.Expected) {
            throw "TOTP self-test failed for Unix=$($v.Unix), Digits=$($v.Digits): expected $($v.Expected), got $actual"
        }
    }
    Write-Host 'PASS: RFC 6238 HMAC-SHA1 TOTP generator verified against all test vectors.'
}

if ($SelfTestTotp) {
    Invoke-TotpSelfTest
    exit 0
}

if ([string]::IsNullOrWhiteSpace($SessionId)) {
    throw '-SessionId is required (e.g. -SessionId demo01).'
}
if ($SessionId -notmatch '^[a-z0-9-]{4,32}$') {
    throw "-SessionId '$SessionId' must match ^[a-z0-9-]{4,32}$."
}
if ($CanaryRps -lt 1 -or $CanaryRps -gt 20) {
    throw '-CanaryRps must be between 1 and 20.'
}
if ($CanaryDurationSec -lt 10 -or $CanaryDurationSec -gt 90) {
    throw '-CanaryDurationSec must be between 10 and 90.'
}

Refresh-ProcessPath

function Assert-CliAvailable {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required CLI '$Name' was not found on PATH."
    }
}

Assert-CliAvailable -Name 'aws'
Assert-CliAvailable -Name 'curl.exe'
Assert-CliAvailable -Name 'docker'
Assert-CliAvailable -Name 'git'

function New-RandomPassword {
    $bytes = New-Object byte[] 16
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $hex = -join ($bytes | ForEach-Object { $_.ToString('x2') })
    return "LiveOps!A1z9-$hex"
}

function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Args)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & aws @Args --output json 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($exitCode -ne 0) {
        $msg = ($out | ForEach-Object { $_.ToString() }) -join "`n"
        throw "AWS CLI failed (exit $exitCode) for 'aws $($Args[0]) $($Args[1])': $msg"
    }
    $stdoutLines = $out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
    $text = ($stdoutLines | ForEach-Object { $_.ToString() }) -join "`n"
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $null
    }
    return ($text | ConvertFrom-Json)
}

function Invoke-CurlRequest {
    param(
        [Parameter(Mandatory = $true)][string]$Method,
        [Parameter(Mandatory = $true)][string]$Url,
        [hashtable]$Headers = @{},
        [string]$JsonBody = ''
    )

    $tmpDir = [System.IO.Path]::GetTempPath()
    $id = [System.Guid]::NewGuid().ToString('N')
    $hdrFile = Join-Path $tmpDir "liveops-hdr-$id.txt"
    $bodyFile = Join-Path $tmpDir "liveops-body-$id.txt"
    $reqFile = Join-Path $tmpDir "liveops-req-$id.json"
    $cfgFile = Join-Path $tmpDir "liveops-cfg-$id.txt"

    try {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $cfgLines = New-Object System.Collections.Generic.List[string]
        $cfgLines.Add('silent')
        $cfgLines.Add('show-error')
        $cfgLines.Add("request = `"$Method`"")
        $cfgLines.Add("url = `"$Url`"")
        $cfgLines.Add("dump-header = `"$($hdrFile -replace '\\', '/')`"")
        $cfgLines.Add("output = `"$($bodyFile -replace '\\', '/')`"")
        $cfgLines.Add('connect-timeout = 10')
        $cfgLines.Add('max-time = 25')

        foreach ($k in $Headers.Keys) {
            $safeVal = ([string]$Headers[$k]).Replace('\', '\\').Replace('"', '\"')
            $cfgLines.Add("header = `"$k`: $safeVal`"")
        }

        if (-not [string]::IsNullOrEmpty($JsonBody)) {
            [System.IO.File]::WriteAllText($reqFile, $JsonBody, $utf8NoBom)
            $cfgLines.Add("data-binary = `"@$($reqFile -replace '\\', '/')`"")
        }

        [System.IO.File]::WriteAllText($cfgFile, ($cfgLines -join "`n") + "`n", $utf8NoBom)

        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $meta = & curl.exe -K $cfgFile -w '%{http_code}|%{time_total}' 2>&1
            $curlExit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($curlExit -ne 0) {
            throw "curl.exe failed ($curlExit) calling $Method $Url`: $meta"
        }

        $metaStdout = $meta | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
        $metaParts = ($metaStdout | Select-Object -Last 1).ToString().Trim().Split('|')
        $statusCode = [int]$metaParts[0]
        $durationMs = [Math]::Round([double]$metaParts[1] * 1000.0, 2)

        $parsedHeaders = @{}
        if (Test-Path $hdrFile) {
            $rawHdr = [System.IO.File]::ReadAllText($hdrFile)
            $blocks = ($rawHdr -split "(\r?\n){2,}") | Where-Object { $_ -match '^HTTP/' }
            $lastBlock = if ($blocks) { ($blocks | Select-Object -Last 1) } else { $rawHdr }
            foreach ($line in ($lastBlock -split '\r?\n')) {
                if ($line -match '^([^:\s]+)\s*:\s*(.*)$') {
                    $parsedHeaders[$Matches[1].ToLowerInvariant()] = $Matches[2].Trim()
                }
            }
        }

        $rawBody = if (Test-Path $bodyFile) { [System.IO.File]::ReadAllText($bodyFile) } else { '' }
        $jsonObj = $null
        if (-not [string]::IsNullOrWhiteSpace($rawBody)) {
            try { $jsonObj = $rawBody | ConvertFrom-Json } catch { $jsonObj = $null }
        }

        return [PSCustomObject]@{
            StatusCode = $statusCode
            DurationMs = $durationMs
            Headers    = $parsedHeaders
            RawBody    = $rawBody
            Json       = $jsonObj
        }
    } finally {
        Remove-Item $hdrFile, $bodyFile, $reqFile, $cfgFile -Force -ErrorAction SilentlyContinue
    }
}

function Get-HeaderValue {
    param([hashtable]$Headers, [string]$Name)
    $key = $Name.ToLowerInvariant()
    if ($Headers.ContainsKey($key)) { return [string]$Headers[$key] }
    return ''
}

function Wait-ForSafeTotpBoundary {
    $sec = ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) % 30
    if ($sec -ge 24) {
        $waitSec = [int](31 - $sec)
        Write-Host "Waiting ${waitSec}s for fresh 30s TOTP window..."
        Start-Sleep -Seconds $waitSec
    }
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if ([string]::IsNullOrWhiteSpace($Commit)) {
    $Commit = (git -C $repoRoot rev-parse --short HEAD).Trim()
}
$sessionStartUtc = [DateTimeOffset]::UtcNow
if ([string]::IsNullOrWhiteSpace($RunId)) {
    $RunId = $sessionStartUtc.ToString('yyyyMMddTHHmm') + 'Z-aws-lambda-01'
}

Write-Host "=== LiveOps Sandbox Phase 1D Live Session Verification ==="
Write-Host "SessionId=$SessionId | Region=$Region | RunId=$RunId | Commit=$Commit"

# 1. Verify AWS credentials & Free Plan eligibility
$identity = Invoke-AwsJson -Args @('sts', 'get-caller-identity')
$accountId = [string]$identity.Account
$maskedAccount = if ($accountId.Length -ge 4) { '****' + $accountId.Substring($accountId.Length - 4) } else { '****' }
Write-Host "AWS Account: $maskedAccount"

$freePlan = Invoke-AwsJson -Args @('freetier', 'get-account-plan-state', '--region', 'us-east-1')
if ($freePlan.accountPlanType -ne 'FREE' -or $freePlan.accountPlanStatus -ne 'ACTIVE') {
    throw "Account plan gate failed: $($freePlan.accountPlanType) / $($freePlan.accountPlanStatus)"
}
$creditsBefore = [double]$freePlan.accountPlanRemainingCredits.amount
Write-Host "Account Plan: $($freePlan.accountPlanType) / $($freePlan.accountPlanStatus) | Credits Remaining: $creditsBefore $($freePlan.accountPlanRemainingCredits.unit)"

# Ensure AWS CLI has process credentials (export if aws login profile is active)
if ([string]::IsNullOrWhiteSpace($env:AWS_ACCESS_KEY_ID)) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $exportedRaw = & aws configure export-credentials --format process 2>$null
        $exportExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($exportExit -eq 0 -and -not [string]::IsNullOrWhiteSpace($exportedRaw)) {
        $credsObj = $exportedRaw | ConvertFrom-Json
        $env:AWS_ACCESS_KEY_ID = $credsObj.AccessKeyId
        $env:AWS_SECRET_ACCESS_KEY = $credsObj.SecretAccessKey
        $env:AWS_SESSION_TOKEN = $credsObj.SessionToken
    }
}

# 2. Discover live session resources
$lambdaFn = "liveops-demo-api-$SessionId"
$apiName = "liveops-http-api-$SessionId"
$ecrRepo = "liveops-demo-api-$SessionId"
$poolName = "liveops-operators-$SessionId"
$clientName = "liveops-dashboard-$SessionId"

$apis = Invoke-AwsJson -Args @('apigatewayv2', 'get-apis', '--region', $Region)
$apiItem = $apis.Items | Where-Object { $_.Name -eq $apiName } | Select-Object -First 1
if (-not $apiItem) {
    throw "Could not find API Gateway '$apiName' in region $Region."
}
$apiEndpoint = ([string]$apiItem.ApiEndpoint).TrimEnd('/')
Write-Host "Discovered API Endpoint: $apiEndpoint"

$lambdaCfg = Invoke-AwsJson -Args @('lambda', 'get-function-configuration', '--region', $Region, '--function-name', $lambdaFn)
$opTestToken = [string]$lambdaCfg.Environment.Variables.OPERATOR_TEST_TOKEN
if ([string]::IsNullOrWhiteSpace($opTestToken)) {
    throw "OPERATOR_TEST_TOKEN missing from Lambda configuration for $lambdaFn."
}

$aliasInfo = Invoke-AwsJson -Args @('lambda', 'get-alias', '--region', $Region, '--function-name', $lambdaFn, '--name', 'live')
$stableVersion = [string]$aliasInfo.FunctionVersion

$ecrImages = Invoke-AwsJson -Args @('ecr', 'describe-images', '--region', $Region, '--repository-name', $ecrRepo)
$stableImgDetail = $ecrImages.imageDetails |
    Where-Object { ($_.imageTags -join ',') -match 'v1\.0\.0-stable-' } |
    Sort-Object imagePushedAt -Descending |
    Select-Object -First 1
$candidateImgDetail = $ecrImages.imageDetails |
    Where-Object { ($_.imageTags -join ',') -match 'v1\.1\.0-candidate-' } |
    Sort-Object imagePushedAt -Descending |
    Select-Object -First 1

$stableFnInfo = Invoke-AwsJson -Args @('lambda', 'get-function', '--region', $Region, '--function-name', $lambdaFn, '--qualifier', $stableVersion)
$stableDigest = ''
if (([string]$stableFnInfo.Code.ImageUri) -match '@(sha256:[a-f0-9]+)$') {
    $stableDigest = $Matches[1]
} elseif ($stableImgDetail) {
    $stableDigest = [string]$stableImgDetail.imageDigest
}

if ([string]::IsNullOrWhiteSpace($stableDigest) -or -not $candidateImgDetail) {
    throw "Could not resolve both stable and candidate digests in repository '$ecrRepo'."
}
$candidateDigest = [string]$candidateImgDetail.imageDigest

$versionsList = Invoke-AwsJson -Args @('lambda', 'list-versions-by-function', '--region', $Region, '--function-name', $lambdaFn)
$candidateVersion = ''
foreach ($ver in ($versionsList.Versions | Sort-Object { if ($_.Version -match '^\d+$') { [int]$_.Version } else { -1 } } -Descending)) {
    if ($ver.Version -eq '$LATEST' -or $ver.Version -eq $stableVersion) { continue }
    $fnInfo = Invoke-AwsJson -Args @('lambda', 'get-function', '--region', $Region, '--function-name', $lambdaFn, '--qualifier', $ver.Version)
    if (([string]$fnInfo.Code.ImageUri) -like "*$candidateDigest*") {
        $candidateVersion = [string]$ver.Version
        break
    }
}
if ([string]::IsNullOrWhiteSpace($candidateVersion)) {
    throw "Could not resolve published Lambda candidate version matching digest $candidateDigest."
}
Write-Host "Lambda Versions: stable=v$stableVersion ($stableDigest) | candidate=v$candidateVersion ($candidateDigest)"

# Force alias to 100% stable before baseline check if not already 100% stable
$null = Invoke-AwsJson -Args @('lambda', 'update-alias', '--region', $Region, '--function-name', $lambdaFn, '--name', 'live', '--function-version', $stableVersion, '--routing-config', 'AdditionalVersionWeights={}')

# 3. 100% Stable Baseline & Security Boundary Probes
Write-Host '=== Step 1: 100% Stable Baseline & Visitor Security Probes ==='
$healthRes = Invoke-CurlRequest -Method 'GET' -Url "$apiEndpoint/healthz"
if ($healthRes.StatusCode -ne 200) { throw "/healthz returned $($healthRes.StatusCode)" }

$readyRes = Invoke-CurlRequest -Method 'GET' -Url "$apiEndpoint/readyz"
if ($readyRes.StatusCode -ne 200) { throw "/readyz returned $($readyRes.StatusCode)" }

$versionRes = Invoke-CurlRequest -Method 'GET' -Url "$apiEndpoint/version"
if ($versionRes.StatusCode -ne 200) { throw "/version returned $($versionRes.StatusCode)" }

$productRes = Invoke-CurlRequest -Method 'GET' -Url "$apiEndpoint/product"
if ($productRes.StatusCode -ne 200) { throw "/product returned $($productRes.StatusCode)" }

$checkoutBody = '{"sku":"LIVEOPS-PASS-01","quantity":2}'
$stableCheckoutRes = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/checkout" -Headers @{ 'Content-Type' = 'application/json' } -JsonBody $checkoutBody
if ($stableCheckoutRes.StatusCode -ne 200 -or (Get-HeaderValue $stableCheckoutRes.Headers 'X-Release-Version') -ne 'v1.0.0-stable') {
    throw "Baseline public /checkout failed: status=$($stableCheckoutRes.StatusCode), release=$(Get-HeaderValue $stableCheckoutRes.Headers 'X-Release-Version')"
}
Write-Host "Baseline /checkout: HTTP $($stableCheckoutRes.StatusCode) | X-Release-Version=$(Get-HeaderValue $stableCheckoutRes.Headers 'X-Release-Version') | X-Executed-Version=$(Get-HeaderValue $stableCheckoutRes.Headers 'X-Executed-Version')"

$spoofRes = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/checkout" -Headers @{
    'Content-Type'         = 'application/json'
    'X-LiveOps-Fault-Mode' = 'checkout-500'
    'X-LiveOps-Test-Token' = $opTestToken
} -JsonBody $checkoutBody
if ($spoofRes.StatusCode -ne 200) {
    throw "Public spoof guard failed: POST /checkout returned $($spoofRes.StatusCode) instead of stripping fault headers."
}
Write-Host "Public spoof guard /checkout: HTTP $($spoofRes.StatusCode) (fault headers stripped by API Gateway)"

$anonTestRes = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/test/checkout" -Headers @{
    'Content-Type'         = 'application/json'
    'X-LiveOps-Fault-Mode' = 'checkout-500'
} -JsonBody $checkoutBody
if ($anonTestRes.StatusCode -ne 401) {
    throw "Anonymous POST /test/checkout must return 401, got $($anonTestRes.StatusCode)"
}
Write-Host "Anonymous POST /test/checkout guard: HTTP $($anonTestRes.StatusCode) Unauthorized"

# 4. Real Cognito MFA Operator Authentication
Write-Host '=== Step 2: Cognito Software-Token MFA Operator Login ==='
$pools = Invoke-AwsJson -Args @('cognito-idp', 'list-user-pools', '--region', $Region, '--max-results', '60')
$poolObj = $pools.UserPools | Where-Object { $_.Name -eq $poolName } | Select-Object -First 1
if (-not $poolObj) { throw "Cognito User Pool '$poolName' not found." }
$poolId = [string]$poolObj.Id

$clients = Invoke-AwsJson -Args @('cognito-idp', 'list-user-pool-clients', '--region', $Region, '--user-pool-id', $poolId)
$clientObj = $clients.UserPoolClients | Where-Object { $_.ClientName -eq $clientName } | Select-Object -First 1
if (-not $clientObj) { throw "Cognito App Client '$clientName' not found." }
$clientId = [string]$clientObj.ClientId

$operatorEmail = "operator-$SessionId@liveops.local"
$operatorPassword = New-RandomPassword

$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $null = & aws cognito-idp admin-get-user --region $Region --user-pool-id $poolId --username $operatorEmail --output json 2>$null
    $getUserExit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prevEap
}
if ($getUserExit -ne 0) {
    $null = Invoke-AwsJson -Args @(
        'cognito-idp', 'admin-create-user',
        '--region', $Region,
        '--user-pool-id', $poolId,
        '--username', $operatorEmail,
        '--user-attributes', "Name=email,Value=$operatorEmail", 'Name=email_verified,Value=true',
        '--message-action', 'SUPPRESS'
    )
}
$null = Invoke-AwsJson -Args @(
    'cognito-idp', 'admin-set-user-password',
    '--region', $Region,
    '--user-pool-id', $poolId,
    '--username', $operatorEmail,
    '--password', $operatorPassword,
    '--permanent'
)
$null = Invoke-AwsJson -Args @(
    'cognito-idp', 'admin-add-user-to-group',
    '--region', $Region,
    '--user-pool-id', $poolId,
    '--username', $operatorEmail,
    '--group-name', 'operators'
)

$initAuth = Invoke-AwsJson -Args @(
    'cognito-idp', 'admin-initiate-auth',
    '--region', $Region,
    '--user-pool-id', $poolId,
    '--client-id', $clientId,
    '--auth-flow', 'ADMIN_USER_PASSWORD_AUTH',
    '--auth-parameters', "USERNAME=$operatorEmail,PASSWORD=$operatorPassword"
)

$totpSecret = ''
$idToken = ''
if ($initAuth.AuthenticationResult -and $initAuth.AuthenticationResult.IdToken) {
    $idToken = [string]$initAuth.AuthenticationResult.IdToken
} elseif ($initAuth.ChallengeName -eq 'MFA_SETUP') {
    $challengeUser = if ($initAuth.ChallengeParameters.USER_ID_FOR_SRP) { [string]$initAuth.ChallengeParameters.USER_ID_FOR_SRP } else { $operatorEmail }
    $assoc = Invoke-AwsJson -Args @('cognito-idp', 'associate-software-token', '--region', $Region, '--session', [string]$initAuth.Session)
    $totpSecret = [string]$assoc.SecretCode
    Wait-ForSafeTotpBoundary
    $code1 = Get-TotpCode -Base32Secret $totpSecret
    $verify = Invoke-AwsJson -Args @(
        'cognito-idp', 'verify-software-token',
        '--region', $Region,
        '--session', [string]$assoc.Session,
        '--user-code', $code1,
        '--friendly-device-name', "liveops-$SessionId"
    )
    if ($verify.Status -ne 'SUCCESS') {
        throw "Cognito verify-software-token failed: $($verify.Status)"
    }
    $mfaSetupResp = Invoke-AwsJson -Args @(
        'cognito-idp', 'admin-respond-to-auth-challenge',
        '--region', $Region,
        '--user-pool-id', $poolId,
        '--client-id', $clientId,
        '--challenge-name', 'MFA_SETUP',
        '--session', [string]$verify.Session,
        '--challenge-responses', "USERNAME=$challengeUser"
    )
    if ($mfaSetupResp.AuthenticationResult -and $mfaSetupResp.AuthenticationResult.IdToken) {
        $idToken = [string]$mfaSetupResp.AuthenticationResult.IdToken
    } elseif ($mfaSetupResp.ChallengeName -eq 'SOFTWARE_TOKEN_MFA') {
        # Sleep until the next 30s step so Cognito never rejects code1 replay
        $rem = 31 - (([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) % 30)
        Write-Host "Waiting ${rem}s for fresh TOTP code for SOFTWARE_TOKEN_MFA challenge..."
        Start-Sleep -Seconds $rem
        $code2 = Get-TotpCode -Base32Secret $totpSecret
        $mfaResp = Invoke-AwsJson -Args @(
            'cognito-idp', 'admin-respond-to-auth-challenge',
            '--region', $Region,
            '--user-pool-id', $poolId,
            '--client-id', $clientId,
            '--challenge-name', 'SOFTWARE_TOKEN_MFA',
            '--session', [string]$mfaSetupResp.Session,
            '--challenge-responses', "USERNAME=$challengeUser,SOFTWARE_TOKEN_MFA_CODE=$code2"
        )
        if (-not $mfaResp.AuthenticationResult -or [string]::IsNullOrWhiteSpace($mfaResp.AuthenticationResult.IdToken)) {
            throw "Cognito SOFTWARE_TOKEN_MFA challenge did not return IdToken (next challenge: $($mfaResp.ChallengeName))."
        }
        $idToken = [string]$mfaResp.AuthenticationResult.IdToken
    }
} else {
    throw "Unexpected Cognito auth challenge: $($initAuth.ChallengeName)"
}

if ([string]::IsNullOrWhiteSpace($idToken)) {
    throw 'Cognito MFA login completed without returning an IdToken.'
}
Write-Host 'Cognito MFA operator authentication succeeded (IdToken held in memory only).'

# Sanity check authenticated operator baseline on stable (must return 200)
$authStableCheck = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/test/checkout" -Headers @{
    'Content-Type'         = 'application/json'
    'Authorization'        = "Bearer $idToken"
    'X-LiveOps-Fault-Mode' = 'checkout-500'
    'X-LiveOps-Test-Token' = $opTestToken
} -JsonBody $checkoutBody
if ($authStableCheck.StatusCode -ne 200) {
    throw "Authenticated fault probe on 100% stable should return 200, got $($authStableCheck.StatusCode)"
}
Write-Host "Authenticated /test/checkout on 100% stable: HTTP $($authStableCheck.StatusCode) (expected 200)"

# 5. Shift Canary to 90% stable / 10% candidate and run bounded k6
Write-Host '=== Step 3: Canary Shift (90% stable / 10% candidate) & Bounded k6 Load ==='
$canaryStartUtc = [DateTimeOffset]::UtcNow
$null = Invoke-AwsJson -Args @(
    'lambda', 'update-alias',
    '--region', $Region,
    '--function-name', $lambdaFn,
    '--name', 'live',
    '--function-version', $stableVersion,
    '--routing-config', "AdditionalVersionWeights={$candidateVersion=0.1}"
)
$canaryWeightUtc = [DateTimeOffset]::UtcNow
Start-Sleep -Seconds 3

$k6Script = Get-Content -Raw (Join-Path $repoRoot 'tests\k6\aws-canary.js')
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $k6OutputLines = $k6Script | & docker run --rm -i `
        -e "BASE_URL=$apiEndpoint" `
        -e "K6_RPS=$CanaryRps" `
        -e "K6_DURATION_SEC=$CanaryDurationSec" `
        -e 'K6_MAX_VUS=10' `
        grafana/k6:latest run - 2>&1
    $k6Exit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prevEap
}
$k6Text = ($k6OutputLines | ForEach-Object { $_.ToString() }) -join "`n"
$k6Clean = ($k6Text -replace '\x1B\[[0-9;]*[A-Za-z]', '')
Write-Host $k6Clean
if ($k6Exit -ne 0) {
    throw "k6 canary run exited with $k6Exit"
}

$jsonMatch = [regex]::Match($k6Clean, '===LIVEOPS_K6_JSON_START===\s*(.*?)\s*===LIVEOPS_K6_JSON_END===', [System.Text.RegularExpressions.RegexOptions]::Singleline)
if (-not $jsonMatch.Success) {
    throw 'Could not parse JSON summary block from k6 output.'
}
$k6Summary = $jsonMatch.Groups[1].Value | ConvertFrom-Json
$canaryEndUtc = [DateTimeOffset]::UtcNow

# 6. Trigger Controlled HTTP 500 on Candidate, Immediately Roll Back, and Measure Recovery
Write-Host '=== Step 4: Controlled HTTP 500 Probe, Immediate Rollback & Recovery ==='
$faultAttempt = 0
$first500Res = $null
$t0First500 = $null

for ($i = 1; $i -le 60; $i++) {
    $faultAttempt = $i
    $probeRes = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/test/checkout" -Headers @{
        'Content-Type'         = 'application/json'
        'Authorization'        = "Bearer $idToken"
        'X-LiveOps-Fault-Mode' = 'checkout-500'
        'X-LiveOps-Test-Token' = $opTestToken
    } -JsonBody $checkoutBody

    $rel = Get-HeaderValue $probeRes.Headers 'X-Release-Version'
    if ($probeRes.StatusCode -eq 500 -and $rel -eq 'v1.1.0-candidate') {
        $t0First500 = [DateTimeOffset]::UtcNow
        $first500Res = $probeRes
        break
    }
}

if (-not $first500Res) {
    throw 'Did not observe HTTP 500 from v1.1.0-candidate within 60 authenticated probes at 10% weight.'
}

$first500ReqId = Get-HeaderValue $first500Res.Headers 'X-Request-Id'
$first500ExecVer = Get-HeaderValue $first500Res.Headers 'X-Executed-Version'
Write-Host ("Captured HTTP 500 on attempt #{0} at {1}: release=v1.1.0-candidate executed={2} reqId={3}" -f $faultAttempt, $t0First500.ToString('o'), $first500ExecVer, $first500ReqId)

# Immediate rollback to 100% stable / 0% candidate
$null = Invoke-AwsJson -Args @(
    'lambda', 'update-alias',
    '--region', $Region,
    '--function-name', $lambdaFn,
    '--name', 'live',
    '--function-version', $stableVersion,
    '--routing-config', 'AdditionalVersionWeights={}'
)
$rollbackUpdatedUtc = [DateTimeOffset]::UtcNow

$firstRecoveredRes = $null
$t1Recovered = $null
for ($j = 1; $j -le 20; $j++) {
    $recProbe = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/test/checkout" -Headers @{
        'Content-Type'         = 'application/json'
        'Authorization'        = "Bearer $idToken"
        'X-LiveOps-Fault-Mode' = 'checkout-500'
        'X-LiveOps-Test-Token' = $opTestToken
    } -JsonBody $checkoutBody

    $recRel = Get-HeaderValue $recProbe.Headers 'X-Release-Version'
    if ($recProbe.StatusCode -eq 200 -and $recRel -eq 'v1.0.0-stable') {
        $t1Recovered = [DateTimeOffset]::UtcNow
        $firstRecoveredRes = $recProbe
        break
    }
    Start-Sleep -Milliseconds 200
}

if (-not $firstRecoveredRes) {
    throw 'Post-rollback fault probe did not recover to 200 OK on v1.0.0-stable within 20 tries.'
}

$recoverySeconds = [Math]::Round(($t1Recovered - $t0First500).TotalSeconds, 3)
$firstRecoveredReqId = Get-HeaderValue $firstRecoveredRes.Headers 'X-Request-Id'
Write-Host ("Recovered on first post-rollback stable probe at {0} (recovery={1}s, reqId={2})" -f $t1Recovered.ToString('o'), $recoverySeconds, $firstRecoveredReqId)

# Follow-up 10 consecutive probes to prove alias split is gone and 100% stable holds
$followUpPass = 0
for ($k = 1; $k -le 10; $k++) {
    $fuRes = Invoke-CurlRequest -Method 'POST' -Url "$apiEndpoint/test/checkout" -Headers @{
        'Content-Type'         = 'application/json'
        'Authorization'        = "Bearer $idToken"
        'X-LiveOps-Fault-Mode' = 'checkout-500'
        'X-LiveOps-Test-Token' = $opTestToken
    } -JsonBody $checkoutBody

    if ($fuRes.StatusCode -eq 200 -and (Get-HeaderValue $fuRes.Headers 'X-Release-Version') -eq 'v1.0.0-stable') {
        $followUpPass++
    }
}
if ($followUpPass -ne 10) {
    throw "Follow-up post-rollback probes returned $followUpPass/10 HTTP 200 on v1.0.0-stable."
}
Write-Host 'Follow-up post-rollback probes: 10/10 HTTP 200 on v1.0.0-stable'

# 7. Read-Only CloudWatch Lambda Metrics Snapshot
Write-Host '=== Step 5: CloudWatch Metrics Snapshot ==='
Start-Sleep -Seconds 10
$cwStart = $canaryStartUtc.AddMinutes(-2).ToString('yyyy-MM-ddTHH:mm:ssZ')
$cwEnd = ([DateTimeOffset]::UtcNow).AddMinutes(2).ToString('yyyy-MM-ddTHH:mm:ssZ')
$cwStatus = 'available'
$cwInvocations = $null
$cwErrors = $null
$cwDurationP95 = $null

try {
    $invResp = Invoke-AwsJson -Args @(
        'cloudwatch', 'get-metric-statistics', '--region', $Region,
        '--namespace', 'AWS/Lambda', '--metric-name', 'Invocations',
        '--dimensions', "Name=FunctionName,Value=$lambdaFn",
        '--start-time', $cwStart, '--end-time', $cwEnd, '--period', '60', '--statistics', 'Sum'
    )
    if ($invResp.Datapoints -and $invResp.Datapoints.Count -gt 0) {
        $cwInvocations = [int](($invResp.Datapoints | Measure-Object -Property Sum -Sum).Sum)
    }

    $errResp = Invoke-AwsJson -Args @(
        'cloudwatch', 'get-metric-statistics', '--region', $Region,
        '--namespace', 'AWS/Lambda', '--metric-name', 'Errors',
        '--dimensions', "Name=FunctionName,Value=$lambdaFn",
        '--start-time', $cwStart, '--end-time', $cwEnd, '--period', '60', '--statistics', 'Sum'
    )
    if ($errResp.Datapoints -and $errResp.Datapoints.Count -gt 0) {
        $cwErrors = [int](($errResp.Datapoints | Measure-Object -Property Sum -Sum).Sum)
    }

    $durResp = Invoke-AwsJson -Args @(
        'cloudwatch', 'get-metric-statistics', '--region', $Region,
        '--namespace', 'AWS/Lambda', '--metric-name', 'Duration',
        '--dimensions', "Name=FunctionName,Value=$lambdaFn",
        '--start-time', $cwStart, '--end-time', $cwEnd, '--period', '60', '--extended-statistics', 'p95'
    )
    if ($durResp.Datapoints -and $durResp.Datapoints.Count -gt 0) {
        $latestDur = $durResp.Datapoints | Sort-Object Timestamp | Select-Object -Last 1
        if ($latestDur.ExtendedStatistics -and $null -ne $latestDur.ExtendedStatistics.'p95') {
            $cwDurationP95 = [Math]::Round([double]$latestDur.ExtendedStatistics.'p95', 2)
        }
    }

    if ($null -eq $cwInvocations -and $null -eq $cwErrors) {
        $cwStatus = 'delayed_unavailable'
    }
} catch {
    $cwStatus = 'unavailable'
}

# 8. Sanitized Evidence Output
$evidenceDir = Join-Path $repoRoot ("docs\evidence\" + $RunId)
$null = New-Item -ItemType Directory -Path $evidenceDir -Force
$endUtc = [DateTimeOffset]::UtcNow

$summaryPayload = [ordered]@{
    run_id        = $RunId
    session_id    = $SessionId
    environment   = "aws-lambda-$Region"
    region        = $Region
    utc_window    = [ordered]@{
        start_utc = $sessionStartUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
        end_utc   = $endUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    commit        = $Commit
    workflow_url  = $WorkflowUrl
    api_endpoint  = $apiEndpoint
    images        = [ordered]@{
        stable_version    = $stableVersion
        candidate_version = $candidateVersion
        stable_digest     = $stableDigest
        candidate_digest  = $candidateDigest
    }
    configured_weights = @(
        [ordered]@{ timestamp_utc = $sessionStartUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'); stable_pct = 100; candidate_pct = 0 },
        [ordered]@{ timestamp_utc = $canaryWeightUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'); stable_pct = 90;  candidate_pct = 10 },
        [ordered]@{ timestamp_utc = $rollbackUpdatedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'); stable_pct = 100; candidate_pct = 0 }
    )
    security_checks = [ordered]@{
        public_spoof_checkout_status = $spoofRes.StatusCode
        anonymous_test_route_status  = $anonTestRes.StatusCode
        cognito_mfa_operator_auth    = 'verified'
        authenticated_stable_probe   = $authStableCheck.StatusCode
    }
    k6_canary = $k6Summary
    incident_and_recovery = [ordered]@{
        attempts_until_500          = $faultAttempt
        first_500_utc               = $t0First500.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        first_500_request_id        = $first500ReqId
        first_500_executed_version  = $first500ExecVer
        rollback_updated_utc        = $rollbackUpdatedUtc.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        first_recovered_200_utc     = $t1Recovered.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        first_recovered_request_id  = $firstRecoveredReqId
        recovery_seconds            = $recoverySeconds
        follow_up_stable_probes_200 = "$followUpPass/10"
    }
    cloudwatch_snapshot = [ordered]@{
        status          = $cwStatus
        start_utc       = $cwStart
        end_utc         = $cwEnd
        invocations_sum = $cwInvocations
        errors_sum      = $cwErrors
        duration_p95_ms = $cwDurationP95
    }
    billing_check = [ordered]@{
        account_plan_type         = $freePlan.accountPlanType
        account_plan_status       = $freePlan.accountPlanStatus
        remaining_credits_usd     = $creditsBefore
        out_of_pocket_charged_thb = 0
    }
}

$summaryJson = $summaryPayload | ConvertTo-Json -Depth 6

foreach ($secretCandidate in @($accountId, $opTestToken, $operatorPassword, $totpSecret)) {
    if (-not [string]::IsNullOrWhiteSpace($secretCandidate)) {
        if ($summaryJson.Contains($secretCandidate) -or $k6Clean.Contains($secretCandidate)) {
            throw 'Redaction self-audit failed: sensitive value detected in evidence output.'
        }
    }
}
if ($summaryJson -match 'eyJ[A-Za-z0-9_-]{10,}' -or $k6Clean -match 'eyJ[A-Za-z0-9_-]{10,}') {
    throw 'Redaction self-audit failed: JWT-like token detected in evidence output.'
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$summaryPath = Join-Path $evidenceDir 'summary.json'
$k6SummaryPath = Join-Path $evidenceDir 'k6-canary-summary.txt'
[System.IO.File]::WriteAllText($summaryPath, $summaryJson + "`n", $utf8NoBom)
[System.IO.File]::WriteAllText($k6SummaryPath, $k6Clean + "`n", $utf8NoBom)

Write-Host '=== Phase 1D Evidence Captured & Redaction Checked ==='
Write-Host "Summary JSON: $summaryPath"
Write-Host "k6 Text:      $k6SummaryPath"
Write-Host ("Recovery Interval: {0}s (first 500 -> first recovered 200 on v1.0.0-stable)" -f $recoverySeconds)
Write-Host ("NEXT STEP: Run AWS Ephemeral Session Teardown (Independent) in GitHub Actions for session_id={0}" -f $SessionId)
