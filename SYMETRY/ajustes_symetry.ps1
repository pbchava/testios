# 1. Habilitar acceso a orígenes de datos entre dominios (1406 = 0) en Intranet local (Zona 1)
$zone1Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\1"
Set-ItemProperty -Path $zone1Path -Name "1406" -Value 0 -Type DWord -Force

# 2. Registrar https://banamexsoaproxy.beta.intranet.banamex.com en Zona 1
$originPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\banamex.com\banamexsoaproxy.beta.intranet"
New-Item -Path $originPath -Force | Out-Null
New-ItemProperty -Path $originPath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null

# 3. Registrar https://localhost en Zona 1
$localhostPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Domains\localhost"
New-Item -Path $localhostPath -Force | Out-Null
New-ItemProperty -Path $localhostPath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null

# 4. Registrar https://127.0.0.1 en Zona 1 (mediante Ranges)
$ipRangePath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ZoneMap\Ranges\Range8448"
New-Item -Path $ipRangePath -Force | Out-Null
New-ItemProperty -Path $ipRangePath -Name ":Range" -Value "127.0.0.1" -PropertyType String -Force | Out-Null
New-ItemProperty -Path $ipRangePath -Name "https" -Value 1 -PropertyType DWord -Force | Out-Null