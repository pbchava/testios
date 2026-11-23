[CmdletBinding()]
param (
    [string]$MsiUrl = "https://sandbox.banamexsoaproxy.banamex.com/omni-account-open/forms/resources/SYMETRY-BUS-OCR.2.1.0.2.msi.txt",
    [string]$ExpectedSha256 = "493FDA53120050F85836032324409BE6C6484F90A0755AE0C6A673BA7626818B",
    [string]$ProductId = "{587E10EE-3F43-4C08-A14E-456673075241}",
    [string]$RestEndpointUrl = "https://aouat.nam.nsroot.net/portal/ServicioWebRest/rest/persistencia/setDataCatQur",
    [string]$SoftwareName = "SYMETRY",
    [string]$LogDirectory = "C:\tempo",
    [int]$BandwidthLimitKBps = 512,
    [string]$MsiInstallArgs = "/qn /norestart ALLUSERS=1",
    [int]$SuccessCode = 200,
    [int]$RestTimeoutSec = 5
)

$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    foreach ($key in $PSBoundParameters.Keys) { $argList += " -$key `"$($PSBoundParameters[$key])`"" }
    Start-Process powershell.exe -ArgumentList $argList -Verb RunAs -WindowStyle Hidden
    exit
}

function Enable-SslBypass {
    if (-not ([System.Management.Automation.PSTypeName]'TrustAllCertsPolicy').Type) {
        Add-Type @"
            using System.Net;
            using System.Security.Cryptography.X509Certificates;
            public class TrustAllCertsPolicy : ICertificatePolicy {
                public bool CheckValidationResult(
                    ServicePoint srvPoint, X509Certificate certificate,
                    WebRequest request, int certificateProblem) {
                    return true;
                }
            }
"@
    }
    [System.Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
    [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
}

Enable-SslBypass

if (-not (Test-Path -Path $LogDirectory)) { New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null }
icacls "$LogDirectory" /grant "SYSTEM:(OI)(CI)F" /grant "Administrators:(OI)(CI)F" /T /Q 2>$null | Out-Null

$LogFile            = Join-Path $LogDirectory "MsiDeploy_$($env:COMPUTERNAME).log"
$StateFile          = Join-Path $LogDirectory "install_state.json"
$DownloadedFileName = [System.IO.Path]::GetFileName(([System.Uri]$MsiUrl).AbsolutePath)
$FinalMsiFileName   = $DownloadedFileName -replace '\.txt$', ''
$MsiDownloadPath    = Join-Path $LogDirectory $DownloadedFileName
$MsiLocalPath       = Join-Path $LogDirectory $FinalMsiFileName
$CleanId            = $ProductId -replace '[^a-zA-Z0-9]', ''
$TaskName           = "AutoDeployMSI_$CleanId"
$QosPolicyName      = "QosLimitMSI_$CleanId"

function Write-AuditLog {
    param ([string]$Message, [string]$Level = "INFO")
    $entry = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] [$Level] $Message"
    Add-Content -Path $LogFile -Value $entry -Encoding UTF8
}

function Register-PersistenceTask {
    if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) {
        Write-AuditLog "Registrando tarea programada '$TaskName' para persistencia al reiniciar." "INFO"
        $psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -MsiUrl `"$MsiUrl`" -ExpectedSha256 `"$ExpectedSha256`" -ProductId `"$ProductId`" -RestEndpointUrl `"$RestEndpointUrl`" -SoftwareName `"$SoftwareName`" -LogDirectory `"$LogDirectory`" -BandwidthLimitKBps $BandwidthLimitKBps -MsiInstallArgs `"$MsiInstallArgs`" -SuccessCode $SuccessCode -RestTimeoutSec $RestTimeoutSec"
        $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $psArgs
        $trigger = New-ScheduledTaskTrigger -AtStartup
        $principal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    }
}

function Remove-QosThrottlePolicy {
    if (Get-Command Remove-NetQosPolicy -ErrorAction SilentlyContinue) {
        Remove-NetQosPolicy -Name $QosPolicyName -Confirm:$false -ErrorAction SilentlyContinue
    }
}

function Invoke-SelfCleanup {
    param ([bool]$DeleteScript = $true)
    Write-AuditLog "Eliminando tarea programada '$TaskName' y politicas temporales." "INFO"
    Remove-QosThrottlePolicy
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -Path $MsiDownloadPath, $MsiLocalPath, $StateFile -Force -ErrorAction SilentlyContinue
    if ($DeleteScript -and (Test-Path $PSCommandPath)) {
        Write-AuditLog "Ejecutando autodestruccion del script: $PSCommandPath" "AUDIT"
        Start-Process cmd.exe -ArgumentList "/c timeout /t 2 /nobreak > NUL & del /f /q `"$PSCommandPath`"" -WindowStyle Hidden
    }
}

function Send-RestNotification {
    param ([int]$StatusCode, [string]$Comentarios = "")
    $cleanComment = ($Comentarios -replace '[\r\n]+', ' ' -replace '<&>', ' ').Trim()
    if ($cleanComment.Length -gt 200) { $cleanComment = $cleanComment.Substring(0, 200) }
    $valueParams = "$($env:COMPUTERNAME)<&>$SoftwareName<&>$StatusCode<&>$cleanComment"
    $payloadObj = @{ TIPO = "50000"; VALUE_PARAMS = $valueParams; DATA = "" }
    $body = [System.Text.RegularExpressions.Regex]::Unescape(($payloadObj | ConvertTo-Json -Compress))
    Write-AuditLog "Invocando servicio REST ($RestEndpointUrl) con timeout de ${RestTimeoutSec}s..." "INFO"
    Enable-SslBypass
    try {
        $utf8Body = [System.Text.Encoding]::UTF8.GetBytes($body)
        $response = Invoke-RestMethod -Uri $RestEndpointUrl -Method POST -ContentType "application/json; charset=utf-8" -Body $utf8Body -TimeoutSec $RestTimeoutSec -ErrorAction Stop
        Write-AuditLog "Respuesta REST recibida correctamente: $($response | ConvertTo-Json -Compress -ErrorAction SilentlyContinue)" "SUCCESS"
    }
    catch {
        $ex = $_.Exception
        $isTimeout = ($ex -is [System.TimeoutException]) -or ($ex -is [System.Threading.Tasks.TaskCanceledException]) -or ($ex -is [System.Net.WebException] -and $ex.Status -eq [System.Net.WebExceptionStatus]::Timeout) -or ($ex.Message -match 'timed out|tiempo de espera')
        if ($isTimeout) {
            Write-AuditLog "TIMEOUT REST: El servicio REST ($RestEndpointUrl) no respondio despues de $RestTimeoutSec segundos." "ERROR"
        } else {
            $httpDetail = ""
            if ($ex.Response) {
                try {
                    $statusNum = [int]$ex.Response.StatusCode
                    $reader = New-Object System.IO.StreamReader($ex.Response.GetResponseStream())
                    $httpDetail = " | HTTP Status: $statusNum | Respuesta: $($reader.ReadToEnd())"
                    $reader.Close()
                } catch {}
            }
            Write-AuditLog "FALLA REST: $($ex.Message)$httpDetail" "ERROR"
        }
        Write-AuditLog "AUDITORIA DATOS NO ENVIADOS AL REST -> Endpoint: [$RestEndpointUrl] | TIPO: [$($payloadObj.TIPO)] | VALUE_PARAMS: [$($payloadObj.VALUE_PARAMS)] | DATA: [$($payloadObj.DATA)] | JSON: $body" "AUDIT"
    }
}

function Test-MsiInstalled {
    param ([string]$TargetProductId)
    $guid = if ($TargetProductId -notmatch '^\{.*\}$') { "{$TargetProductId}" } else { $TargetProductId }
    return (Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$guid") -or (Test-Path "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\$guid")
}

function Invoke-ThrottledDownload {
    param ([string]$Url, [string]$DestinationPath, [int]$LimitKBps)
    Write-AuditLog "Iniciando descarga desde $Url hacia $DestinationPath con limite estricto de $LimitKBps KB/s..." "INFO"
    Enable-SslBypass

    if ($LimitKBps -gt 0 -and (Get-Command New-NetQosPolicy -ErrorAction SilentlyContinue)) {
        try {
            Remove-QosThrottlePolicy
            $bitsPerSecond = [long]$LimitKBps * 8192
            New-NetQosPolicy -Name $QosPolicyName -AppPathNameMatchCondition "powershell.exe" -ThrottleRateActionBitsPerSecond $bitsPerSecond -ErrorAction Stop | Out-Null
            Write-AuditLog "Politica QoS '$QosPolicyName' aplicada ($bitsPerSecond bps)." "INFO"
        } catch {
            Write-AuditLog "No se pudo aplicar NetQosPolicy (se usara throttling por stream): $($_.Exception.Message)" "WARN"
        }
    }

    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.Method = "GET"
    $request.AllowReadStreamBuffering = $false
    $request.Proxy = [System.Net.WebRequest]::GetSystemWebProxy()
    $request.Proxy.Credentials = [System.Net.CredentialCache]::DefaultNetworkCredentials

    $response = $null
    $remoteStream = $null
    $localFileStream = $null

    try {
        $response = $request.GetResponse()
        $remoteStream = $response.GetResponseStream()
        $localFileStream = [System.IO.File]::Create($DestinationPath)

        $buffer = New-Object byte[] 1024
        $bytesPerSecondLimit = $LimitKBps * 1024
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        [long]$totalBytesRead = 0

        while (($read = $remoteStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $localFileStream.Write($buffer, 0, $read)
            if ($LimitKBps -gt 0) {
                $totalBytesRead += $read
                $expectedElapsedMs = ($totalBytesRead * 1000.0) / $bytesPerSecondLimit
                $actualElapsedMs = $stopwatch.Elapsed.TotalMilliseconds
                if ($expectedElapsedMs -gt $actualElapsedMs) {
                    $sleepMs = [int]($expectedElapsedMs - $actualElapsedMs)
                    if ($sleepMs -gt 0) {
                        Start-Sleep -Milliseconds $sleepMs
                    }
                }
            }
        }
        Write-AuditLog "Descarga completada en $DestinationPath" "INFO"
    }
    finally {
        if ($localFileStream) { $localFileStream.Dispose() }
        if ($remoteStream) { $remoteStream.Dispose() }
        if ($response) { $response.Close() }
        Remove-QosThrottlePolicy
    }
}

Write-AuditLog "=== INICIANDO PROCESO DE DESPLIEGUE MSI ($SoftwareName) ===" "INFO"
Register-PersistenceTask

if (Test-MsiInstalled -TargetProductId $ProductId) {
    Write-AuditLog "El software $SoftwareName ($ProductId) ya se encuentra instalado en el sistema." "WARN"
    Send-RestNotification -StatusCode 204 -Comentarios "Software previamente instalado en el equipo"
    Invoke-SelfCleanup -DeleteScript $true
    exit 0
}

$downloadValid = $false
for ($dlAttempt = 1; $dlAttempt -le 3; $dlAttempt++) {
    try {
        if (Test-Path $MsiDownloadPath) { Remove-Item $MsiDownloadPath -Force }
        Invoke-ThrottledDownload -Url $MsiUrl -DestinationPath $MsiDownloadPath -LimitKBps $BandwidthLimitKBps
        $actualHash = (Get-FileHash -Path $MsiDownloadPath -Algorithm SHA256).Hash
        if ($actualHash -eq $ExpectedSha256.ToUpper()) {
            Write-AuditLog "Checksum SHA256 validado correctamente en '$DownloadedFileName': $actualHash" "SUCCESS"
            $downloadValid = $true
            break
        } else {
            Write-AuditLog "AUDITORIA DE CORRUPCION (Intento $dlAttempt/3): '$DownloadedFileName' corrupto. Esperado: [$ExpectedSha256] | Obtenido: [$actualHash]." "AUDIT"
            Remove-Item $MsiDownloadPath -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-AuditLog "Error durante la descarga (Intento $dlAttempt/3): $($_.Exception.Message)" "ERROR"
    }
}

if (-not $downloadValid) {
    $errMsg = "Fallo critico: No se pudo descargar un archivo MSI integro tras 3 intentos."
    Write-AuditLog $errMsg "ERROR"
    Send-RestNotification -StatusCode 409 -Comentarios $errMsg
    Invoke-SelfCleanup -DeleteScript $true
    exit 1
}

try {
    if (Test-Path $MsiLocalPath) { Remove-Item -Path $MsiLocalPath -Force -ErrorAction Stop }
    Rename-Item -Path $MsiDownloadPath -NewName $FinalMsiFileName -Force -ErrorAction Stop
    Unblock-File -Path $MsiLocalPath -ErrorAction SilentlyContinue
    Write-AuditLog "Archivo renombrado y desbloqueado exitosamente de '$DownloadedFileName' a '$FinalMsiFileName'." "INFO"
} catch {
    $renameErr = "Error critico al renombrar '$DownloadedFileName' a '$FinalMsiFileName': $($_.Exception.Message)"
    Write-AuditLog $renameErr "ERROR"
    Send-RestNotification -StatusCode 409 -Comentarios $renameErr
    Invoke-SelfCleanup -DeleteScript $true
    exit 1
}

$state = @{ Attempts = 0; LastError = "" }
if (Test-Path $StateFile) {
    try {
        $loaded = Get-Content -Path $StateFile -Raw | ConvertFrom-Json
        $state.Attempts = [int]$loaded.Attempts
        $state.LastError = [string]$loaded.LastError
    } catch { Write-AuditLog "Archivo de estado corrupto, reiniciando contador." "WARN" }
}

$installSuccess = $false
$msiLogPath = Join-Path $LogDirectory "msiexec_detail.log"
while ($state.Attempts -lt 3) {
    $state.Attempts++
    $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
    Write-AuditLog "Ejecutando instalacion de '$FinalMsiFileName' (Intento $($state.Attempts) de 3)..." "INFO"
    $msiArgsList = @("/i", "`"$MsiLocalPath`"") + ($MsiInstallArgs -split '\s+' | Where-Object { $_ -ne '' }) + @("/L*v", "`"$msiLogPath`"")
    try {
        $process = Start-Process -FilePath "msiexec.exe" -ArgumentList $msiArgsList -Wait -PassThru -NoNewWindow
        if ($process.ExitCode -eq 0 -or $process.ExitCode -eq 3010) {
            Write-AuditLog "Instalacion exitosa de '$FinalMsiFileName'. Codigo msiexec: $($process.ExitCode)" "SUCCESS"
            $installSuccess = $true
            break
        } else {
            $state.LastError = "msiexec fallo con codigo de salida $($process.ExitCode) en intento $($state.Attempts)."
            Write-AuditLog $state.LastError "ERROR"
            $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
            Start-Sleep -Seconds 5
        }
    } catch {
        $state.LastError = "Excepcion al lanzar msiexec: $($_.Exception.Message)"
        Write-AuditLog $state.LastError "ERROR"
        $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
        Start-Sleep -Seconds 5
    }
}

if ($installSuccess) {
    Send-RestNotification -StatusCode $SuccessCode -Comentarios "Instalacion completada correctamente"
    Invoke-SelfCleanup -DeleteScript $true
    exit 0
} else {
    Write-AuditLog "Se alcanzo el limite maximo de 3 intentos de instalacion fallidos." "ERROR"
    Send-RestNotification -StatusCode 409 -Comentarios $state.LastError
    Invoke-SelfCleanup -DeleteScript $true
    exit 1
}