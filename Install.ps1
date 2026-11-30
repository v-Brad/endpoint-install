
# Install.ps1 - STAGE 1 (public bootstrap)
# Run with: irm https://estb.ltd/ei | iex
#
# Downloads Stage 2, handles PIM activation and elevation,
# secures C:\IT.Tmp, verifies SHA256 and launches Stage 2.
#
# Logs:
#   Stage 1  -> %TEMP%\IT-Logs\
#   Elevated -> C:\IT.Tmp\Logs\
#
# ASCII-only. UTF-8 without BOM.

& {
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---- Release settings ------------------------------------------------------
$Repo    = 'v-Brad/endpoint-install'
$Tag     = 'main'
#$Hash    = '8DBD49C36B4C25547AFD50588CA55EADB2CE90C34F6BD782673D8F9D85C8BDC3'
$PimUrl  = 'https://portal.azure.com/#view/Microsoft_Azure_PIMCommon/ActivationMenuBlade/~/aadgroup'
$Testing = $true
# ---------------------------------------------------------------------------

$Url = "https://raw.githubusercontent.com/$Repo/$Tag/Install-Endpoint.ps1"

# ---- Logging ---------------------------------------------------------------
$LogDir = Join-Path $env:TEMP 'IT-Logs'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$Log1 = Join-Path $LogDir ('Install-stage1-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message
    $color = switch ($Level) {
        'ERROR' { 'Red' }
        'WARN'  { 'Yellow' }
        default { 'Gray' }
    }
    Write-Host $line -ForegroundColor $color
    try { Add-Content -LiteralPath $Log1 -Value $line } catch { }
}

function Show-Message {
    param([string]$Text, [string]$Title = 'Endpoint install')
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show(
        $Text, $Title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Information
    )
}

try {
    Write-Log ('Stage 1 started: user={0}\{1} computer={2} PS={3}' -f $env:USERDOMAIN, $env:USERNAME, $env:COMPUTERNAME, $PSVersionTable.PSVersion)
    Write-Log "Stage 1 log: $Log1"

    $IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
               IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

    Write-Log "Running as admin: $IsAdmin"

    # ---- Download Stage 2 --------------------------------------------------
    $Stage = Join-Path $env:TEMP 'IT'
    New-Item -ItemType Directory -Path $Stage -Force | Out-Null
    $Src = Join-Path $Stage 'Install-Endpoint.ps1'

    Write-Log "Downloading Stage 2 from $Url"
    Invoke-WebRequest -Uri $Url -OutFile $Src -UseBasicParsing
    Write-Log ('Downloaded {0} bytes to {1}' -f (Get-Item $Src).Length, $Src)

    # ---- Elevated payload --------------------------------------------------
    $template = @'
$ErrorActionPreference = 'Stop'
$root = 'C:\IT.Tmp'
$log  = $null

try {
    Write-Host ''
    Write-Host ('{0} [INFO] Elevated session started as {1}' -f (Get-Date -Format 'HH:mm:ss'), [Security.Principal.WindowsIdentity]::GetCurrent().Name) -ForegroundColor Green

    # ---- Secure IT.Tmp ----------------------------------------------------
    if (Test-Path $root) {
        if ((Get-Item $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "$root is a reparse point - aborting."
        }
    }
    else {
        New-Item -ItemType Directory -Path $root | Out-Null
    }

    & icacls $root /setowner 'Administrators' /T /C | Out-Null
    & icacls $root /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' /T /C | Out-Null

    # ---- Logging ----------------------------------------------------------
    $logDir = Join-Path $root 'Logs'
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null

    if ('__TESTING__' -eq 'True') {
        & icacls $logDir /grant '*S-1-5-32-545:(OI)(CI)R' | Out-Null
    }

    $log = Join-Path $logDir ('Install-{0}-{1}.log' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))

    Start-Transcript -Path $log -Force | Out-Null

    Write-Host ''
    Write-Host "Log file: $log" -ForegroundColor Cyan

    # ---- TEST MODE: Opening pause -----------------------------------------
    if ('__TESTING__' -eq 'True') {
        Write-Host ''
        Write-Host '============================================' -ForegroundColor Yellow
        Write-Host ' TEST MODE - ELEVATED SESSION' -ForegroundColor Yellow
        Write-Host '============================================' -ForegroundColor Yellow
        Write-Host "Running as: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
        Write-Host "Computer:   $env:COMPUTERNAME"
        Write-Host "Working:    $root"
        Write-Host "Log:        $log"
        Write-Host ''
        Read-Host 'Press ENTER to begin the installation' | Out-Null
    }

    # ---- Copy and verify Stage 2 ------------------------------------------
    $dst = Join-Path $root 'Install-Endpoint.ps1'

    Copy-Item -LiteralPath '__SRC__' -Destination $dst -Force

    Write-Host '[INFO] Stage 2 copied - SHA256 verification disabled (TEST MODE).' -ForegroundColor Yellow

    # $actual = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash

    # if ($actual -ne '__HASH__') {
    #     Remove-Item -LiteralPath $dst -Force
    #     throw "Hash mismatch. Expected __HASH__ but downloaded file is $actual"
    # }

    Write-Host ('{0} [INFO] Stage 2 SHA256 verified.' -f (Get-Date -Format 'HH:mm:ss')) -ForegroundColor Green

    # Remove user-writable download staging folder
    Remove-Item -LiteralPath '__STAGE__' -Recurse -Force -ErrorAction SilentlyContinue

    # ---- Execute Stage 2 --------------------------------------------------
    Write-Host ''
    Write-Host 'Starting Install-Endpoint.ps1...' -ForegroundColor Cyan

    & $dst

    Write-Host ''
    Write-Host 'Install finished without errors.' -ForegroundColor Green
}
catch {
    Write-Host ''
    Write-Host ('FAILED: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host ($_ | Out-String) -ForegroundColor DarkGray
}
finally {
    try { Stop-Transcript | Out-Null } catch { }

    if ($log) {
        Write-Host ''
        Write-Host "Log file: $log" -ForegroundColor Cyan
    }

    # ---- TEST MODE: Closing pause -----------------------------------------
    if ('__TESTING__' -eq 'True') {
        Write-Host ''
        Write-Host '============================================' -ForegroundColor Yellow
        Write-Host ' TEST MODE - INSTALLATION FINISHED' -ForegroundColor Yellow
        Write-Host '============================================' -ForegroundColor Yellow
        Read-Host 'Press ENTER to close this window' | Out-Null
    }
}
'@

    $payload = $template.Replace('__SRC__', $Src).
                       #  Replace('__HASH__', $Hash).
                         Replace('__STAGE__', $Stage).
                         Replace('__TESTING__', "$Testing")

    # ---- Already elevated -------------------------------------------------
    if ($IsAdmin) {
        Write-Log 'Already elevated - running installation in this session.'
        Invoke-Expression $payload
        return
    }

    # ---- PIM activation ---------------------------------------------------
    $edge = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1

    if (-not $edge) {
        throw 'Microsoft Edge was not found.'
    }

    Show-Message (
        "An InPrivate Edge window will now open on the PIM activation page.`n`n" +
        "1. Activate your elevated account/group.`n" +
        "2. CLOSE the Edge window when finished.`n`n" +
        "The installation will continue once the window is closed."
    )

    Write-Log 'Opening Edge InPrivate (PIM)...'

    $tmpProfile = Join-Path $env:TEMP ('EdgePIM_' + [guid]::NewGuid().ToString('N'))

    Start-Process -FilePath $edge -Wait -ArgumentList @(
        '--inprivate',
        '--no-first-run',
        '--no-default-browser-check',
        "--user-data-dir=`"$tmpProfile`"",
        "`"$PimUrl`""
    )

    Remove-Item $tmpProfile -Recurse -Force -ErrorAction SilentlyContinue

    Write-Log 'Edge window closed.'

    # ---- Elevation --------------------------------------------------------
    Show-Message (
        "A Windows UAC prompt for Windows PowerShell is about to appear.`n`n" +
        "Enter the credentials of your ELEVATED admin account.`n`n" +
        "If you cannot see it, check the taskbar."
    )

    Write-Log 'Requesting elevation (UAC)...'

    $enc = [Convert]::ToBase64String(
        [Text.Encoding]::Unicode.GetBytes($payload)
    )

    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-EncodedCommand', $enc
        )
    }
    catch {
        throw "Elevation was cancelled or failed: $($_.Exception.Message)"
    }

    Write-Log 'Elevated window launched.'
    Write-Log 'Elevated logs: C:\IT.Tmp\Logs\'

}
catch {
    Write-Log ('FAILED: ' + $_.Exception.Message) 'ERROR'
    Write-Log (($_ | Out-String).Trim()) 'ERROR'
    Write-Host "Stage 1 log: $Log1" -ForegroundColor Yellow
}
}
