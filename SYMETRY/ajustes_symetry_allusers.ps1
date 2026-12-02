# 0. Asegurar que Windows aplique las zonas de HKLM a todos los usuarios (desactivar solo-HKCU si existiera)
$secPolicyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings"
if (Test-Path $secPolicyPath) {
    Set-ItemProperty -Path $secPolicyPath -Name "Security_HKLM_only" -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
}

# 1. Habilitar acceso a orígenes de datos entre dominios (1406 = 0) en Intranet local (Zona 1) para todo el equipo
$zone1Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\1"
New-Item -Path $zone1Path -Force | Out-Null
Set-ItemProperty -Path $zone1Path -Name "1406" -Value 0 -Type DWord -Force

# 2. Registrar https://banamexsoaproxy.beta.intranet.banamex.com en Zona 1 (HKLM)
$originPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\banamex.com\banamexsoaproxy.beta.intranet"
New-Item -Path $originPath -Force | Out-Null
New-ItemProperty -Path $originPath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null

# 3. Registrar https://localhost en Zona 1 (HKLM)
$localhostPath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\localhost"
New-Item -Path $localhostPath -Force | Out-Null
New-ItemProperty -Path $localhostPath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null

# 4. Registrar https://127.0.0.1 en Zona 1 (HKLM mediante Ranges)
$ipRangePath = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Ranges\Range8448"
New-Item -Path $ipRangePath -Force | Out-Null
New-ItemProperty -Path $ipRangePath -Name ":Range" -Value "127.0.0.1" -PropertyType String -Force | Out-Null
New-ItemProperty -Path $ipRangePath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null

# 5. Modificacion de perfiles existentes
New-Item -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings" -Force | Out-Null
New-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings" -Name "Security_HKLM_only" -Value 1 -PropertyType DWord -Force | Out-Null

# 6. VERIFICACION
Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\1" -Name 1406
Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\banamex.com\banamexsoaproxy.beta.intranet" -Name https
Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\localhost" -Name https
Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Ranges\Range8448"

Stop-Process -Name "msedge" -Force -ErrorAction SilentlyContinue