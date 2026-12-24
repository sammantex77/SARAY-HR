# SARAY TEXTILE HR - ZKTeco Roster Reader (READ ONLY)
# Reads employee IDs and names from the fingerprint terminal and exports a local CSV.
# It does NOT delete, enroll, or modify any users or attendance records.
# Run in 32-bit Windows PowerShell on the factory PC where zkemkeeper is installed.

$ErrorActionPreference = "Stop"
$DeviceIP = "192.168.1.99"
$DevicePort = 4370
$CommKey = 0
$OutputPath = Join-Path $env:USERPROFILE "Desktop\SARAY_Device_Roster.csv"

if ([IntPtr]::Size -ne 4) {
    Write-Host "ERROR: Please run this script in 32-bit Windows PowerShell." -ForegroundColor Red
    Write-Host "Use: C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
    exit 1
}

try {
    $zk = New-Object -ComObject "zkemkeeper.ZKEM.1"
} catch {
    Write-Host "ERROR: zkemkeeper SDK/COM is not installed or registered." -ForegroundColor Red
    Write-Host $_.Exception.Message
    exit 1
}

$connected = $false
try {
    $connected = $zk.Connect_Net($DeviceIP, $DevicePort)
    if (-not $connected) {
        throw "Could not connect to device $DeviceIP:$DevicePort. Check LAN connection and device settings."
    }

    if (-not $zk.SetCommPassword($CommKey)) {
        Write-Host "WARNING: SDK did not confirm Comm Key setup; continuing with configured key 0." -ForegroundColor Yellow
    }

    if (-not $zk.ReadAllUserID()) {
        throw "Device connected, but SDK could not read the user ID list."
    }

    $rows = New-Object System.Collections.Generic.List[object]
    $userId = ""
    $name = ""
    $password = ""
    $privilege = 0
    $enabled = $false

    while ($zk.GetAllUserID([ref]$userId, [ref]$privilege, [ref]$password, [ref]$name)) {
        $id = [string]$userId
        $displayName = [string]$name
        $isEnabled = $true

        # Try the newer SSR method to retrieve full user details.
        try {
            $uId = $id
            $uName = ""
            $uPassword = ""
            $uPrivilege = 0
            $uEnabled = $false
            if ($zk.SSR_GetAllUserInfo($uId, [ref]$uName, [ref]$uPassword, [ref]$uPrivilege, [ref]$uEnabled)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$uName)) { $displayName = [string]$uName }
                $privilege = $uPrivilege
                $isEnabled = [bool]$uEnabled
            }
        } catch {
            # Keep the basic GetAllUserID values if SSR_GetAllUserInfo is unsupported.
        }

        if (-not [string]::IsNullOrWhiteSpace($id)) {
            $rows.Add([pscustomobject]@{
                EmployeeID = $id
                FullName = $displayName.Trim()
                DevicePrivilege = $privilege
                Enabled = $isEnabled
                DeviceIP = $DeviceIP
                RetrievedAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            })
        }
    }

    if ($rows.Count -eq 0) {
        throw "No user records were returned. No file was created."
    }

    $rows | Sort-Object EmployeeID | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8
    Write-Host "SUCCESS: Read $($rows.Count) user records from the device." -ForegroundColor Green
    Write-Host "Roster CSV saved to: $OutputPath"
    Write-Host "This was a read-only operation; no device data was changed."
} catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if ($connected) {
        try { $zk.Disconnect() | Out-Null } catch {}
    }
}
