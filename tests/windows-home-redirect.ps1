#Requires -Version 5.1
# A PC where another program (OrCAD/Cadence) set HOME to AppData\Roaming\SPB_Data.
# The official `claude install` then puts claude.exe under $HOME\.local\bin, not $USERPROFILE\.local\bin.
# 2026-12-05 customer: the installer stopped at 5/7 although Claude Code was installed.
# -ExpectFailure runs an older installer as a control and passes only if it stops at 5/7.
# ASCII only: this file has no BOM.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Ref,
    [switch]$ExpectFailure
)

$ErrorActionPreference = 'Stop'
$script:Failures = 0
function Check($name, [bool]$ok) {
    if ($ok) { Write-Host "PASS  $name" } else { Write-Host "FAIL  $name"; $script:Failures++ }
}
function Normalize([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    return [IO.Path]::GetFullPath($Path).TrimEnd([char[]]@('\', '/'))
}
function Same([string]$Left, [string]$Right) {
    return [string]::Equals((Normalize $Left), (Normalize $Right), [StringComparison]::OrdinalIgnoreCase)
}

# Same shortcut as windows-claude-path-smoke.yml: the runner already has Node, Python and Git;
# a scoop shim skips Scoop's administrator bootstrap, which this test is not about.
$shimDir = Join-Path $env:RUNNER_TEMP 'home-redirect-shim'
New-Item -ItemType Directory -Path $shimDir -Force | Out-Null
Set-Content -LiteralPath (Join-Path $shimDir 'scoop.cmd') -Encoding ASCII -Value "@echo off`r`nexit /b 0"
$toolDirs = foreach ($toolName in @('node', 'python', 'git')) {
    Split-Path (Get-Command $toolName -CommandType Application -ErrorAction Stop).Path -Parent
}
$userEntries = @([Environment]::GetEnvironmentVariable('PATH', 'User') -split ';' | Where-Object { $_ })
[Environment]::SetEnvironmentVariable('PATH', (@($toolDirs + $userEntries | Select-Object -Unique) -join ';'), 'User')

$redirectedHome = Join-Path $env:APPDATA 'SPB_Data'
New-Item -ItemType Directory -Path $redirectedHome -Force | Out-Null
$env:HOME = $redirectedHome
$homeBin = Join-Path $redirectedHome '.local\bin'
$profileBin = Join-Path $env:USERPROFILE '.local\bin'
Check 'no Claude under USERPROFILE before install' (!(Test-Path -LiteralPath (Join-Path $profileBin 'claude.exe')))

$env:CLAUDE_SETUP_REF = $Ref
$installerUrl = "https://raw.githubusercontent.com/$env:GITHUB_REPOSITORY/$Ref/install.ps1"
$installer = Invoke-RestMethod -Uri $installerUrl -ErrorAction Stop

function Invoke-Installer {
    $env:PATH = "$shimDir;$env:PATH"
    try { Invoke-Expression $installer | Out-Host; return $null }
    catch { return $_.Exception.Message }
}

$firstError = Invoke-Installer
Write-Host "first run error: $firstError"

# Whatever our installer does, the official installer must have honoured HOME.
# If this fails, the runner did not reproduce the customer PC and the rest proves nothing.
Check 'official installer put claude.exe under HOME' (Test-Path -LiteralPath (Join-Path $homeBin 'claude.exe'))
Check 'official installer did not use USERPROFILE' (!(Test-Path -LiteralPath (Join-Path $profileBin 'claude.exe')))

if ($ExpectFailure) {
    Check 'old installer stops at 5/7 Claude Code' ($null -ne $firstError -and $firstError -match '5/7 Claude Code')
} else {
    Check 'installer completes' ($null -eq $firstError)

    $userPath = [Environment]::GetEnvironmentVariable('PATH', 'User')
    $first = @($userPath -split ';' | Where-Object { $_ })[0]
    Check 'HOME\.local\bin is first in saved User PATH' (Same $first $homeBin)

    # A newly opened terminal gets only the saved PATH.
    $env:PATH = $userPath + ';' + [Environment]::GetEnvironmentVariable('PATH', 'Machine')
    $resolved = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue
    Check 'fresh PATH resolves claude to HOME\.local\bin' ($null -ne $resolved -and (Same $resolved.Path (Join-Path $homeBin 'claude.exe')))
    $version = if ($resolved) { (& $resolved.Path --version 2>&1) -join '' } else { '' }
    Check 'claude --version works' ($version -match '\(Claude Code\)')

    # Where does Claude Code itself keep its config on this PC? An unauthenticated print run is enough to create it.
    $probe = Start-Job -ScriptBlock { param($exe) & $exe -p 'hi' 2>&1 | Out-Null } -ArgumentList $resolved.Path
    $null = Wait-Job $probe -Timeout 60
    Stop-Job $probe -ErrorAction SilentlyContinue; Remove-Job $probe -Force -ErrorAction SilentlyContinue
    $homeConfig = Test-Path -LiteralPath (Join-Path $redirectedHome '.claude.json')
    $profileConfig = Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.claude.json')
    Write-Host "claude.json under HOME: $homeConfig / under USERPROFILE: $profileConfig"
    # 2026-12-05 CI: the executable follows HOME but the config stays under USERPROFILE.
    Check 'Claude Code keeps its config in exactly one home' ($homeConfig -xor $profileConfig)

    # Usage mode must sit next to the config Claude Code actually reads.
    $configRoot = if ($homeConfig) { $redirectedHome } else { $env:USERPROFILE }
    $settingsPath = Join-Path $configRoot '.claude\settings.json'
    $statusLine = if (Test-Path -LiteralPath $settingsPath) { (Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json).statusLine.command } else { '' }
    Check "usage mode connected under $configRoot\.claude" ($statusLine -match 'usage-line.mjs')

    $secondError = Invoke-Installer
    Write-Host "second run error: $secondError"
    Check 'rerun completes' ($null -eq $secondError)
}

if ($script:Failures -gt 0) { throw "$script:Failures check(s) failed." }
Write-Host 'All checks passed.'
