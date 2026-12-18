param(
    [string]$Runtime = "win-x64",
    [switch]$FrameworkDependent,
    [string]$OutputDir = ""
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $ScriptDir "dist\$Runtime"
}

$SelfContained = if ($FrameworkDependent) { "false" } else { "true" }

Write-Host "==> Running unit tests..."
dotnet test (Join-Path $ScriptDir "StealthSleep.sln") -c Release

New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

Write-Host "==> Publishing StealthSleep.exe (Tray App, self-contained=$SelfContained)..."
dotnet publish (Join-Path $ScriptDir "StealthSleep.App\StealthSleep.App.csproj") `
    -c Release -r $Runtime `
    --self-contained $SelfContained `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:DebugType=none `
    -o $OutputDir

Write-Host "==> Publishing stealth-sleep.exe (CLI, self-contained=$SelfContained)..."
dotnet publish (Join-Path $ScriptDir "StealthSleep.Cli\StealthSleep.Cli.csproj") `
    -c Release -r $Runtime `
    --self-contained $SelfContained `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:DebugType=none `
    -o $OutputDir

Write-Host ""
Write-Host "==> Build complete! Output:"
Write-Host "    Tray App: $(Join-Path $OutputDir 'StealthSleep.exe')"
Write-Host "    CLI:      $(Join-Path $OutputDir 'stealth-sleep.exe')"
