[CmdletBinding()]
param(
    [string]$MsiPath = "C:\tempo1\SYMETRY-BUS-OCR.2.1.0.2.msi",
    [string]$LogPath = "C:\tempo1\msi_en.log",
    [string]$Guid = "{E121A1FF-CBA1-4B68-A197-ED5E2B6AECD2}_is1",
    [string]$ExpectedLanguage = "english",
    [string]$ExpectedDisplayName = "SymetryBusOCR version 2.1.0.2"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $MsiPath)) {
    throw "No se encontro el MSI en: $MsiPath"
}

$logDir = Split-Path -Path $LogPath -Parent
if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
    New-Item -Path $logDir -ItemType Directory -Force | Out-Null
}

$msiArgs = @(
    "/i", "`"$MsiPath`"",
    "/qn",
    "/norestart",
    "/L*V", "`"$LogPath`""
)

Write-Output "Instalando $MsiPath (sin EXE_PARAMS)..."
$proc = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgs -Wait -PassThru -NoNewWindow
$exitCode = $proc.ExitCode
Write-Output "msiexec ExitCode: $exitCode"

# 0 = exito, 3010 = exito con reinicio pendiente
if ($exitCode -notin @(0, 3010)) {
    exit $exitCode
}

$uninstallPaths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$Guid",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$Guid"
)

$patched = $false
foreach ($path in $uninstallPaths) {
    if (Test-Path -LiteralPath $path) {
        Set-ItemProperty -LiteralPath $path -Name "Inno Setup: Language" -Value $ExpectedLanguage -Force
        Set-ItemProperty -LiteralPath $path -Name "DisplayName" -Value $ExpectedDisplayName -Force

        $entry = Get-ItemProperty -LiteralPath $path
        Write-Output "Parche aplicado en $path | DisplayName='$($entry.DisplayName)' | Language='$($entry.'Inno Setup: Language')'"
        $patched = $true
    }
}

if (-not $patched) {
    Write-Warning "No se encontro la clave $Guid en 64 ni en 32 bits para aplicar el parche."
}

exit $exitCode