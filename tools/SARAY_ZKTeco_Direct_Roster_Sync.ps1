# SARAY TEXTILE HR - ZKTeco Direct Roster Sync (READ ONLY)
# Reads device users and POSTs them to the Cloudflare roster endpoint.
# Does not delete/edit device users or attendance logs.
# Run in 32-bit Windows PowerShell on factory PC with zkemkeeper installed.

$ErrorActionPreference = "Stop"
$DeviceIP = "192.168.1.99"
$DevicePort = 4370
$CommKey = 0
$ReceiverUrl = "https://saray-attendance.sammantex77.workers.dev/api/device-users"
$BridgeToken = Read-Host "Enter existing SARAY BRIDGE TOKEN"
$OutputPath = Join-Path $env:USERPROFILE "Desktop\SARAY_Device_Roster_LastSync.csv"

if ([IntPtr]::Size -ne 4) {
  Write-Host "Run this in 32-bit Windows PowerShell:" -ForegroundColor Red
  Write-Host "C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
  exit 1
}
if ([string]::IsNullOrWhiteSpace($BridgeToken)) { throw "Bridge token is required." }

try { $zk = New-Object -ComObject "zkemkeeper.ZKEM.1" }
catch { Write-Host "zkemkeeper SDK/COM unavailable." -ForegroundColor Red; throw }

$connected = $false
try {
  $connected = $zk.Connect_Net($DeviceIP, $DevicePort)
  if (-not $connected) { throw "Could not connect to device ${DeviceIP}:$DevicePort" }
  try { $zk.SetCommPassword($CommKey) | Out-Null } catch {}
  # Some zkemkeeper SDK builds expose ReadAllUserID with no arguments,
  # while others do not expose that overload. Treat it as optional and
  # rely on GetAllUserID enumeration below, which is the actual roster read.
  try { $null = $zk.ReadAllUserID() } catch {
    Write-Host "ReadAllUserID overload unavailable in this SDK; continuing with GetAllUserID." -ForegroundColor Yellow
  }

  $rows = New-Object System.Collections.Generic.List[object]
  # zkemkeeper COM GetAllUserID expects six by-reference arguments.
  # Use strongly typed variables to avoid PowerShell COM ref/string conversion errors.
  $enrollNo = 0
  $machineNo = 0
  $deviceName = ""
  $devicePassword = ""
  $devicePrivilege = 0
  $deviceEnabled = $false
  while ($zk.GetAllUserID(
      [ref]$enrollNo,
      [ref]$machineNo,
      [ref]$deviceName,
      [ref]$devicePassword,
      [ref]$devicePrivilege,
      [ref]$deviceEnabled
    )) {
    $id = [string]$enrollNo
    $displayName = [string]$deviceName
    $enabled = [bool]$deviceEnabled
    if ([string]::IsNullOrWhiteSpace($displayName)) {
      try {
        $uId = [int]$enrollNo; $uName = ""; $uPassword = ""; $uPrivilege = 0; $uEnabled = $false
        if ($zk.SSR_GetAllUserInfo($uId, [ref]$uName, [ref]$uPassword, [ref]$uPrivilege, [ref]$uEnabled)) {
          if (-not [string]::IsNullOrWhiteSpace([string]$uName)) { $displayName = [string]$uName }
          $enabled = [bool]$uEnabled
        }
      } catch {}
    }
    if (-not [string]::IsNullOrWhiteSpace($id)) {
      $rows.Add([pscustomobject]@{
        employee_number = $id.Trim()
        full_name = $displayName.Trim()
        enabled = $enabled
      })
    }
  }
  if ($rows.Count -eq 0) { throw "No device users returned; nothing sent." }

  $rows | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
  $payload = @{ device_ip = $DeviceIP; users = @($rows) } | ConvertTo-Json -Depth 5
  $headers = @{ "X-SARAY-BRIDGE-KEY" = $BridgeToken }
  $response = Invoke-RestMethod -Uri $ReceiverUrl -Method Post -Headers $headers -ContentType "application/json" -Body $payload -TimeoutSec 60

  Write-Host "Cloud sync response:" -ForegroundColor Cyan
  $response | Format-List
  Write-Host "Read $($rows.Count) device users. Local backup: $OutputPath" -ForegroundColor Green
  Write-Host "Read-only device operation; no records were deleted."
} finally {
  if ($connected) { try { $zk.Disconnect() | Out-Null } catch {} }
}
