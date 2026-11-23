--INSTALACION DESDE UN CMD (segundo plano)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell.exe -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\tempo\Deploy-MsiPackage.ps1 -BandwidthLimitKBps 100' -WindowStyle Hidden"

--COMO VER EL TAMAÑO DEL ARCHIVO en DESCARGA DESDE UN POWERSHELL
while ($true) {
    Clear-Host
    $f = Get-Item "C:\tempo\SYMETRY-BUS-OCR.2.1.0.2.msi.txt" -ErrorAction SilentlyContinue
    if (-not $f) { "Descarga finalizada o archivo renombrado."; break }
    "Bytes: $($f.Length) | MB: $([math]::Round($f.Length / 1MB, 3)) | Hora: $(Get-Date -Format 'HH:mm:ss')"
    Start-Sleep -Seconds 1
}

--BORRAR MANUALMENTE
msiexec.exe /x '{587E10EE-3F43-4C08-A14E-456673075241}' /qn

--BORRAR TEMPORALES
Remove-Item "C:\tempo\MsiDeploy_*.log", "C:\tempo\msiexec_detail.log", "C:\tempo\test_install.log", "C:\tempo\install_state.json", "C:\tempo\SYMETRY-BUS-OCR.2.1.0.2.msi*" -Force -ErrorAction SilentlyContinue