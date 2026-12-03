param(
    [string]$Ref = "@PINNED_REF@",
    [string]$InstallRoot = (Join-Path $env:USERPROFILE ".kingstack"),
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$PublicRepo = if ($env:KINGSTACK_PUBLIC_RELEASE_REPO) { $env:KINGSTACK_PUBLIC_RELEASE_REPO.Trim() } else { "hassanGH-GG/homebrew-kingstack" }
$ReleaseBase = if ($env:KINGSTACK_PUBLIC_RELEASE_BASE_URL) { $env:KINGSTACK_PUBLIC_RELEASE_BASE_URL.TrimEnd("/") } else { "https://github.com/$PublicRepo/releases/download" }
$ApiUrl = if ($env:KINGSTACK_PUBLIC_RELEASE_API_URL) { $env:KINGSTACK_PUBLIC_RELEASE_API_URL.Trim() } else { "https://api.github.com/repos/$PublicRepo/releases/latest" }

$UnstampedRef = "@PINNED_" + "REF@"
if (($Ref -eq $UnstampedRef -or [string]::IsNullOrWhiteSpace($Ref)) -and $env:KINGSTACK_REF) {
    $Ref = $env:KINGSTACK_REF.Trim()
}

if ($Ref -eq $UnstampedRef -or [string]::IsNullOrWhiteSpace($Ref)) {
    $headers = @{ "Accept" = "application/vnd.github+json"; "User-Agent" = "kingstack-installer" }
    $releaseInfo = Invoke-RestMethod -Uri $ApiUrl -Headers $headers -TimeoutSec 20
    $Ref = ([string]$releaseInfo.tag_name).Trim()
}

if ($Ref -notmatch '^v\d+\.\d+\.\d+$') {
    throw "kingstack install: expected release tag vX.Y.Z, got '$Ref'"
}

$Checkout = Join-Path $InstallRoot "checkout"
$BinDir = Join-Path $InstallRoot "bin"
$LocalBin = Join-Path $env:USERPROFILE ".local\bin"
$BinExe = Join-Path $BinDir "kingstack.exe"
$CmdShim = Join-Path $LocalBin "kingstack.cmd"
$AssetExe = "kingstack-windows-x86_64.exe"
$AssetBundle = "kingstack-bundle-$Ref.tar.gz"

if ($DryRun) {
    Write-Output "kingstack: would download $ReleaseBase/$Ref/$AssetBundle and $ReleaseBase/$Ref/$AssetExe"
    Write-Output "kingstack: would install checkout into $Checkout"
    Write-Output "kingstack: would write $BinExe and $CmdShim"
    Write-Output "kingstack: would run $BinExe setup --root $Checkout"
    return
}

if ((Test-Path $Checkout) -and -not (Test-Path (Join-Path $Checkout ".install-complete"))) {
    throw "kingstack install: $Checkout exists without .install-complete; move it aside and re-run"
}

function Assert-Sha256 {
    param([string]$FilePath, [string]$ShaPath)
    $expected = ((Get-Content -Raw -Path $ShaPath).Trim() -split '\s+')[0].ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($expected)) {
        throw "kingstack install: empty checksum in $ShaPath"
    }
    $actual = (Get-FileHash -Algorithm SHA256 -Path $FilePath).Hash.ToLowerInvariant()
    if ($actual -ne $expected) {
        throw "kingstack install: checksum mismatch for $FilePath (expected $expected, got $actual)"
    }
}

function Clone-PinnedUpstream {
    param([string]$Name, [string]$Url, [string]$Pin, [string]$Dest)
    if (Test-Path (Join-Path $Dest ".install-complete")) {
        Write-Output "${Name}: kept $Dest"
        return
    }
    if (Test-Path $Dest) {
        throw "kingstack install: $Dest exists without .install-complete; move it aside and re-run"
    }
    $parent = Split-Path -Parent $Dest
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    $staging = Join-Path $parent (".{0}.staging.{1}" -f (Split-Path -Leaf $Dest), $PID)
    if (Test-Path $staging) { Remove-Item -Recurse -Force $staging }
    & git clone --quiet --no-checkout --filter=blob:none $Url $staging 2>$null
    if ($LASTEXITCODE -ne 0) {
        if (Test-Path $staging) { Remove-Item -Recurse -Force $staging }
        & git clone --quiet --no-checkout $Url $staging
        if ($LASTEXITCODE -ne 0) { throw "kingstack install: git clone failed for $Url" }
    }
    $sha = (& git -C $staging rev-parse --verify --quiet "$Pin^{commit}").Trim()
    if ($LASTEXITCODE -ne 0 -or -not $sha.StartsWith($Pin)) {
        Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue
        throw "kingstack install: $Name revision $Pin not found"
    }
    & git -C $staging -c advice.detachedHead=false checkout --quiet --detach $sha
    if ($LASTEXITCODE -ne 0) {
        Remove-Item -Recurse -Force $staging -ErrorAction SilentlyContinue
        throw "kingstack install: checkout failed for $Name at $sha"
    }
    New-Item -ItemType File -Force -Path (Join-Path $staging ".install-complete") | Out-Null
    Move-Item -Path $staging -Destination $Dest
    Write-Output "${Name}: installed $sha at $Dest"
}

$needCheckout = $true
if (Test-Path (Join-Path $Checkout ".install-complete")) {
    $curTagPath = Join-Path $Checkout ".release-tag"
    if ((Test-Path $curTagPath) -and ((Get-Content -Raw -Path $curTagPath).Trim() -eq $Ref)) {
        $needCheckout = $false
        Write-Output "kingstack: kept $Checkout"
    }
}

New-Item -ItemType Directory -Force -Path $InstallRoot, $BinDir, $LocalBin | Out-Null
$DlStage = Join-Path $InstallRoot ("tmp-install-{0}" -f $PID)
if (Test-Path $DlStage) { Remove-Item -Recurse -Force $DlStage }
New-Item -ItemType Directory -Force -Path $DlStage | Out-Null

try {
    $tmpExe = Join-Path $DlStage $AssetExe
    $tmpExeSha = Join-Path $DlStage "$AssetExe.sha256"
    Invoke-WebRequest -Uri "$ReleaseBase/$Ref/$AssetExe" -OutFile $tmpExe -UseBasicParsing
    Invoke-WebRequest -Uri "$ReleaseBase/$Ref/$AssetExe.sha256" -OutFile $tmpExeSha -UseBasicParsing
    Assert-Sha256 -FilePath $tmpExe -ShaPath $tmpExeSha

    if ($needCheckout) {
        $tmpBundle = Join-Path $DlStage $AssetBundle
        $tmpBundleSha = Join-Path $DlStage "$AssetBundle.sha256"
        Invoke-WebRequest -Uri "$ReleaseBase/$Ref/$AssetBundle" -OutFile $tmpBundle -UseBasicParsing
        Invoke-WebRequest -Uri "$ReleaseBase/$Ref/$AssetBundle.sha256" -OutFile $tmpBundleSha -UseBasicParsing
        Assert-Sha256 -FilePath $tmpBundle -ShaPath $tmpBundleSha

        $checkoutStage = Join-Path $InstallRoot (".checkout.staging.{0}" -f $PID)
        if (Test-Path $checkoutStage) { Remove-Item -Recurse -Force $checkoutStage }
        New-Item -ItemType Directory -Force -Path $checkoutStage | Out-Null

        $tarExe = (Get-Command tar.exe -ErrorAction SilentlyContinue).Source
        if (-not $tarExe) { $tarExe = (Get-Command tar -ErrorAction Stop).Source }
        & $tarExe -xzf $tmpBundle -C $checkoutStage
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $checkoutStage "VERSION"))) {
            throw "kingstack install: failed to extract $AssetBundle"
        }

        $relDir = Join-Path $checkoutStage "target\release"
        New-Item -ItemType Directory -Force -Path $relDir | Out-Null
        Copy-Item -Force -Path $tmpExe -Destination (Join-Path $relDir "kingstack.exe")
        Set-Content -NoNewline -Path (Join-Path $relDir ".release-tag") -Value "$Ref`n" -Encoding Ascii
        Set-Content -NoNewline -Path (Join-Path $checkoutStage ".release-tag") -Value "$Ref`n" -Encoding Ascii
        New-Item -ItemType File -Force -Path (Join-Path $checkoutStage ".install-complete") | Out-Null

        $backup = Join-Path $InstallRoot (".checkout.backup.{0}" -f $PID)
        if (Test-Path $backup) { Remove-Item -Recurse -Force $backup }
        if (Test-Path $Checkout) {
            Move-Item -Path $Checkout -Destination $backup
        }
        try {
            Move-Item -Path $checkoutStage -Destination $Checkout
        } catch {
            if ((Test-Path $backup) -and -not (Test-Path $Checkout)) {
                Move-Item -Path $backup -Destination $Checkout
            }
            throw
        }
        if (Test-Path $backup) { Remove-Item -Recurse -Force $backup -ErrorAction SilentlyContinue }
        Write-Output "kingstack: installed bundle $Ref at $Checkout"
    }

    $checkoutExe = Join-Path $Checkout "target\release\kingstack.exe"
    if (-not (Test-Path $checkoutExe)) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $checkoutExe) | Out-Null
        Copy-Item -Force -Path $tmpExe -Destination $checkoutExe
        Set-Content -NoNewline -Path (Join-Path (Split-Path -Parent $checkoutExe) ".release-tag") -Value "$Ref`n" -Encoding Ascii
    }
    Copy-Item -Force -Path $tmpExe -Destination $BinExe
} finally {
    if (Test-Path $DlStage) { Remove-Item -Recurse -Force $DlStage -ErrorAction SilentlyContinue }
}

$shimLines = @(
    "@echo off",
    "setlocal",
    ('if "%KINGSTACK_ROOT%"=="" set "KINGSTACK_ROOT={0}"' -f $Checkout),
    ('"{0}" %*' -f $BinExe)
)
Set-Content -Path $CmdShim -Value ($shimLines -join "`r`n") -Encoding Ascii

$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
$parts = @()
if ($userPath) {
    $parts = $userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
}
$hasLocalBin = $parts | Where-Object { $_.TrimEnd('\').Equals($LocalBin.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) }
if (-not $hasLocalBin) {
    $newUserPath = if ($parts.Count -gt 0) { ($parts + $LocalBin) -join ';' } else { $LocalBin }
    [Environment]::SetEnvironmentVariable("Path", $newUserPath, "User")
    $env:Path = "$LocalBin;$env:Path"
}

if (Get-Command git -ErrorAction SilentlyContinue) {
    $pstackPin = (Get-Content -Path (Join-Path $Checkout "pstack-upstream.txt") -TotalCount 1).Trim()
    $headroomLines = Get-Content -Path (Join-Path $Checkout "headroom-upstream.txt")
    $headroomPin = ([string]$headroomLines[0]).Trim()
    $headroomRepo = if ($headroomLines.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace($headroomLines[1])) {
        ([string]$headroomLines[1]).Trim()
    } else {
        "https://github.com/headroomlabs-ai/headroom.git"
    }
    $pluginsRepo = if ($env:KINGSTACK_PLUGINS_REPO) { $env:KINGSTACK_PLUGINS_REPO } else { "https://github.com/cursor/plugins.git" }
    if ($env:KINGSTACK_HEADROOM_REPO) { $headroomRepo = $env:KINGSTACK_HEADROOM_REPO }
    Clone-PinnedUpstream -Name "plugins" -Url $pluginsRepo -Pin $pstackPin -Dest (Join-Path $InstallRoot "upstreams\plugins\$pstackPin")
    Clone-PinnedUpstream -Name "headroom" -Url $headroomRepo -Pin $headroomPin -Dest (Join-Path $InstallRoot "upstreams\headroom\$headroomPin")
} else {
    Write-Warning "git is not installed; install Git for Windows, then re-run install.ps1 or clone cursor/plugins and headroomlabs-ai/headroom."
}

& $BinExe setup --root $Checkout
if ($LASTEXITCODE -ne 0) { throw "kingstack setup failed with exit code $LASTEXITCODE" }
Write-Output "installed: restart your shell if PATH changed, then run: kingstack check --all --mode staged"
