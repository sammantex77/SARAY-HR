# SARAY TEXTILE HR - ZKTeco Direct Roster Sync (READ ONLY)
$ErrorActionPreference = "Stop"
$DeviceIP = "192.168.1.99"
$DevicePort = 4370
$CommKey = 0
$ReceiverUrl = "https://saray-attendance.sammantex77.workers.dev/api/device-users"
$BridgeToken = Read-Host "Enter existing SARAY BRIDGE TOKEN"
$OutputPath = Join-Path $env:USERPROFILE "Desktop\SARAY_Device_Roster_LastSync.csv"

if ([IntPtr]::Size -ne 4) {
  Write-Host "Run 32-bit Windows PowerShell:" -ForegroundColor Red
  Write-Host "C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
  exit 1
}
if ([string]::IsNullOrWhiteSpace($BridgeToken)) { throw "Bridge token is required." }
try { $zk = New-Object -ComObject "zkemkeeper.ZKEM.1" }
catch { Write-Host "zkemkeeper SDK/COM unavailable." -ForegroundColor Red; throw }

$connected = $false
try {
  $connected = [bool]$zk.Connect_Net($DeviceIP, $DevicePort)
  if (-not $connected) { throw ("Could not connect to device " + $DeviceIP + ":" + $DevicePort) }
  try { $zk.SetCommPassword($CommKey) | Out-Null } catch {}

  $rows = New-Object System.Collections.Generic.List[object]
  $loadedMachine = $null
  foreach ($machine in @(1, 0)) {
    try {
      $loaded = [bool]$zk.ReadAllUserID([int]$machine)
      if (-not $loaded) { continue }
      $enrollNo = ""; $uName = ""; $uPassword = ""; $uPrivilege = 0; $uEnabled = $false
      while ($zk.SSR_GetAllUserInfo(
          [int]$machine, [ref]$enrollNo, [ref]$uName,
          [ref]$uPassword, [ref]$uPrivilege, [ref]$uEnabled
        )) {
        $id = [string]$enrollNo
        $displayName = [string]$uName
        if (-not [string]::IsNullOrWhiteSpace($id)) {
          if ([string]::IsNullOrWhiteSpace($displayName)) { $displayName = "Employee " + $id }
          $rows.Add([pscustomobject]@{
            employee_number = $id.Trim()
            full_name = $displayName.Trim()
            enabled = [bool]$uEnabled
          })
        }
        $enrollNo = ""; $uName = ""; $uPassword = ""; $uPrivilege = 0; $uEnabled = $false
      }
      if ($rows.Count -gt 0) { $loadedMachine = $machine; break }
    } catch {
      Write-Host ("Roster read attempt for machine number " + $machine + " failed: " + $_.Exception.Message) -ForegroundColor Yellow
    }
  }

  if ($rows.Count -eq 0) {
    throw "Connected to device, but this SDK returned no roster. No CSV upload or cloud sync was performed. Check SDK method support and device machine number."
  }
  $uniqueRows = @($rows | Sort-Object employee_number -Unique)
  $uniqueRows | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
  Write-Host ("Device roster read OK: " + $uniqueRows.Count + " users (machine " + $loadedMachine + ").") -ForegroundColor Green
  Write-Host ("Local CSV backup: " + $OutputPath) -ForegroundColor Green

  $payload = @{ device_ip = $DeviceIP; users = @($uniqueRows) } | ConvertTo-Json -Depth 5
  $headers = @{ "X-SARAY-BRIDGE-KEY" = $BridgeToken }
  $response = Invoke-RestMethod -Uri $ReceiverUrl -Method Post -Headers $headers -ContentType "application/json" -Body $payload -TimeoutSec 60
  Write-Host "Cloud sync response:" -ForegroundColor Cyan
  $response | Format-List
  Write-Host "Read-only operation; no device users or attendance records were deleted." -ForegroundColor Green
} finally {
  if ($connected) { try { $zk.Disconnect() | Out-Null } catch {} }
}
