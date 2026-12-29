<#
.SYNOPSIS
    Pro Terminal & Dev Suite Setup Utility (WPF GUI + Interactive TUI).
.DESCRIPTION
    Modular, idempotent installer and configurator for:
      - Prerequisites (Winget, PowerShell 7 x64 MSI, Windows Terminal, Git, GitHub CLI, WSL2 + Kali)
      - Prompt Engines & Addons (Oh My Posh, Starship, Clink + clink-completions, Terminal-Icons, PSReadLine)
      - Nerd Fonts & Bangla Fallback (JetBrainsMono NF + Nirmala UI)
      - Distinct Per-Profile Themes & Dynamic Tab Switcher (wt-theme)
      - WSL Kali Linux (Zsh 5.9 + Autosuggestions + Syntax Highlighting + Starship)
      - IDE Terminals (VS Code Tokyo Night, VS Code Insiders Catppuccin Mocha, Visual Studio 18)
      - T3 Code Global Setup + Git Safe/Auth Readiness
.PARAMETER Mode
    Auto (WPF GUI if desktop interactive, else TUI), Gui, Tui, or Check.
.PARAMETER Tui
    Shortcut switch to force Terminal UI mode.
.PARAMETER CheckOnly
    Run prerequisite & status audit without modifying anything.
#>
[CmdletBinding()]
param(
    [ValidateSet('Auto', 'Gui', 'Tui', 'Check')]
    [string]$Mode = 'Auto',
    [switch]$Tui,
    [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Tui) { $Mode = 'Tui' }
if ($CheckOnly) { $Mode = 'Check' }

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
try {
    [Console]::InputEncoding = $utf8NoBom
    [Console]::OutputEncoding = $utf8NoBom
} catch {}
$OutputEncoding = $utf8NoBom

# ==============================================================================
# 1. GLOBAL PATHS, STATE & HELPERS
# ==============================================================================

$script:StateDir = Join-Path $env:LOCALAPPDATA 'ProTerminalSuite'
$script:ResumeFlag = Join-Path $script:StateDir 'resume-after-reboot.flag'
$script:LogSink = $null

function Get-EffectiveScriptPath {
    if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
        return $PSCommandPath
    }
    $cached = Join-Path $script:StateDir 'shellforge-cached.ps1'
    if (-not (Test-Path $script:StateDir)) {
        New-Item -ItemType Directory -Path $script:StateDir -Force | Out-Null
    }
    $rawText = $null
    foreach ($frame in (Get-PSCallStack)) {
        try {
            $posText = $frame.Position.StartScriptPosition.GetFullScript()
            if ($posText -and $posText -match 'Get-EffectiveScriptPath' -and $posText.Length -gt 5000) {
                $rawText = $posText
                break
            }
        } catch {}
    }
    if (-not $rawText -and $MyInvocation -and $MyInvocation.MyCommand -and $MyInvocation.MyCommand.ScriptBlock) {
        $cand = $MyInvocation.MyCommand.ScriptBlock.Ast.Extent.Text
        if ($cand -and $cand.Length -gt 5000) { $rawText = $cand }
    }
    if (-not $rawText) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $rawText = Invoke-RestMethod -Uri 'https://raw.githubusercontent.com/jahid-ekbal/shellforge/development/main.ps1' -UseBasicParsing
        } catch {}
    }
    if ($rawText -and $rawText.Length -gt 5000) {
        [System.IO.File]::WriteAllText($cached, $rawText, $utf8NoBom)
        return $cached
    }
    if (Test-Path $cached) {
        return $cached
    }
    return $null
}
$script:EffectiveScriptPath = Get-EffectiveScriptPath

function Write-SuiteLog {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERR', 'STEP')]
        [string]$Level = 'INFO'
    )
    $ts = (Get-Date).ToString('HH:mm:ss')
    $line = "[$ts] [$Level] $Message"
    if ($script:LogSink) {
        $script:LogSink.Enqueue($line)
    } else {
        $color = switch ($Level) {
            'OK'   { 'Green' }
            'WARN' { 'Yellow' }
            'ERR'  { 'Red' }
            'STEP' { 'Cyan' }
            default { 'Gray' }
        }
        Write-Host $line -ForegroundColor $color
    }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-PendingReboot {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    foreach ($k in $keys) {
        if (Test-Path $k) { return $true }
    }
    return $false
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machinePath;$userPath"
}

function Invoke-ElevatedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$ArgumentList
    )
    if (Test-IsAdmin) {
        $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Wait -PassThru -NoNewWindow
        return $p.ExitCode
    }
    Write-SuiteLog "Requesting UAC elevation for: $FilePath $ArgumentList" 'WARN'
    $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Verb RunAs -Wait -PassThru
    return $p.ExitCode
}

function Write-Utf8File {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Add-UserPathEntry {
    param([Parameter(Mandatory = $true)][string]$Dir)
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $current) { $current = '' }
    $parts = $current -split ';' | Where-Object { $_ -and $_.Trim() -ne '' }
    foreach ($p in $parts) {
        if ($p.TrimEnd('\').Equals($Dir.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
            return
        }
    }
    $updated = if ($parts.Count -gt 0) { ($parts + $Dir) -join ';' } else { $Dir }
    [Environment]::SetEnvironmentVariable('Path', $updated, 'User')
    Refresh-SessionPath
    Write-SuiteLog "Added to User PATH: $Dir" 'OK'
}

function Invoke-StripJsonComments {
    param([string]$Raw)
    $sb = New-Object System.Text.StringBuilder
    $inStr = $false
    $esc = $false
    $len = $Raw.Length
    for ($i = 0; $i -lt $len; $i++) {
        $c = $Raw[$i]
        $n = if ($i + 1 -lt $len) { $Raw[$i + 1] } else { [char]0 }
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true; [void]$sb.Append($c); continue }
        if ($c -eq '/' -and $n -eq '/') {
            while ($i -lt $len -and $Raw[$i] -ne "`n") { $i++ }
            [void]$sb.Append("`n")
            continue
        }
        if ($c -eq '/' -and $n -eq '*') {
            $i += 2
            while ($i + 1 -lt $len -and -not ($Raw[$i] -eq '*' -and $Raw[$i + 1] -eq '/')) { $i++ }
            $i++
            continue
        }
        [void]$sb.Append($c)
    }
    $clean = [regex]::Replace($sb.ToString(), ',(\s*[}\]])', '$1')
    return $clean
}

# ==============================================================================
# 2. PREREQUISITE AUDIT ENGINE
# ==============================================================================

function Invoke-NativeQuiet {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = (& $FilePath @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $code = $LASTEXITCODE
        return [pscustomobject]@{ Output = $out; ExitCode = $code }
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Get-ClinkExePath {
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'clink\clink_x64.exe'),
        (Join-Path $env:ProgramFiles 'clink\clink_x64.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $cmd = Get-Command 'clink_x64.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-RealGhExe {
    $std = Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'
    if (Test-Path $std) { return $std }
    $cmd = Get-Command 'gh.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-WslState {
    $svc = Get-Service -Name 'WSLService', 'LxssManager' -ErrorAction SilentlyContinue | Select-Object -First 1
    $wslExe = Get-Command 'wsl.exe' -ErrorAction SilentlyContinue
    $hasFeature = $false
    $distros = @()

    if ($svc -or $wslExe) {
        try {
            $prevEnc = [Console]::OutputEncoding
            [Console]::OutputEncoding = [System.Text.Encoding]::Unicode
            $stRes = Invoke-NativeQuiet -FilePath 'wsl.exe' -Arguments @('--status')
            $lsRes = Invoke-NativeQuiet -FilePath 'wsl.exe' -Arguments @('-l', '-q')
            [Console]::OutputEncoding = $prevEnc
            $distros = @($lsRes.Output -split "`r?`n" | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' })
            if ($stRes.ExitCode -eq 0 -or $svc) {
                $hasFeature = $true
            }
        } catch {
            if ($svc) { $hasFeature = $true }
        }
    }

    return [pscustomobject]@{
        FeatureReady = $hasFeature
        ServiceName  = if ($svc) { "$($svc.Name) ($($svc.Status))" } else { 'Not Detected' }
        Distros      = $distros
        HasKali      = ($distros -contains 'kali-linux')
    }
}

function Get-PrereqReport {
    $items = New-Object System.Collections.Generic.List[object]

    $winget = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    $items.Add([pscustomobject]@{ Name = 'Winget'; Category = 'Core'; Installed = ($null -ne $winget); Detail = if ($winget) { 'Available' } else { 'Missing (App Installer)' } })

    $pwsh = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
    $pwshVer = if ($pwsh) { (Invoke-NativeQuiet -FilePath $pwsh.Source -Arguments @('-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()')).Output.Trim() } else { '' }
    $items.Add([pscustomobject]@{ Name = 'PowerShell 7 x64'; Category = 'Core'; Installed = ($null -ne $pwsh); Detail = if ($pwsh) { "v$pwshVer" } else { 'Missing (MSI Installer ready)' } })

    $wt = Get-Command 'wt.exe' -ErrorAction SilentlyContinue
    $items.Add([pscustomobject]@{ Name = 'Windows Terminal'; Category = 'Core'; Installed = ($null -ne $wt); Detail = if ($wt) { 'Installed' } else { 'Missing' } })

    $git = Get-Command 'git.exe' -ErrorAction SilentlyContinue
    $gitVer = if ($git) { (Invoke-NativeQuiet -FilePath $git.Source -Arguments @('--version')).Output.Trim() } else { '' }
    $items.Add([pscustomobject]@{ Name = 'Git for Windows'; Category = 'Core'; Installed = ($null -ne $git); Detail = if ($git) { $gitVer } else { 'Missing' } })

    $ghExe = Get-RealGhExe
    $ghDetail = 'Missing'
    if ($ghExe) {
        $ghRes = Invoke-NativeQuiet -FilePath $ghExe -Arguments @('auth', 'status')
        $ghDetail = if ($ghRes.ExitCode -eq 0) { 'Authenticated' } else { 'Installed (Login needed)' }
    }
    $items.Add([pscustomobject]@{ Name = 'GitHub CLI (gh)'; Category = 'Core'; Installed = ($null -ne $ghExe); Detail = $ghDetail })

    $wslState = Get-WslState
    $items.Add([pscustomobject]@{ Name = 'WSL2 Platform'; Category = 'WSL'; Installed = $wslState.FeatureReady; Detail = if ($wslState.FeatureReady) { $wslState.ServiceName } else { 'Feature disabled (Needs enable + reboot)' } })
    $items.Add([pscustomobject]@{ Name = 'Kali Linux (WSL)'; Category = 'WSL'; Installed = $wslState.HasKali; Detail = if ($wslState.HasKali) { 'Installed' } elseif ($wslState.Distros.Count -gt 0) { "Installed: $($wslState.Distros -join ', ')" } else { 'Not installed' } })

    $omp = Get-Command 'oh-my-posh.exe' -ErrorAction SilentlyContinue
    $ompVer = if ($omp) { (Invoke-NativeQuiet -FilePath $omp.Source -Arguments @('--version')).Output.Trim() } else { '' }
    $items.Add([pscustomobject]@{ Name = 'Oh My Posh'; Category = 'Engines'; Installed = ($null -ne $omp); Detail = if ($omp) { "v$ompVer" } else { 'Missing' } })

    $starship = Get-Command 'starship.exe' -ErrorAction SilentlyContinue
    $stVer = if ($starship) { ((Invoke-NativeQuiet -FilePath $starship.Source -Arguments @('--version')).Output -split "`r?`n" | Select-Object -First 1) } else { '' }
    $items.Add([pscustomobject]@{ Name = 'Starship'; Category = 'Engines'; Installed = ($null -ne $starship); Detail = if ($starship) { $stVer } else { 'Missing' } })

    $clink = Get-ClinkExePath
    $items.Add([pscustomobject]@{ Name = 'Clink (CMD)'; Category = 'Engines'; Installed = ($null -ne $clink); Detail = if ($clink) { 'Installed' } else { 'Missing' } })

    $ccOk = Test-Path (Join-Path $env:LOCALAPPDATA 'clink\clink-completions\git.lua')
    $items.Add([pscustomobject]@{ Name = 'clink-completions'; Category = 'Engines'; Installed = $ccOk; Detail = if ($ccOk) { 'Installed' } else { 'Missing' } })

    $jbFont = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts', 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction SilentlyContinue | ForEach-Object { $_.PSObject.Properties } | Where-Object { $_.Name -match 'JetBrainsMono NF' } | Select-Object -First 1)
    $items.Add([pscustomobject]@{ Name = 'JetBrainsMono NF'; Category = 'Fonts'; Installed = ($null -ne $jbFont); Detail = if ($jbFont) { 'Installed' } else { 'Missing' } })

    $ti7 = Test-Path (Join-Path $env:USERPROFILE 'Documents\PowerShell\Modules\Terminal-Icons')
    $ti5 = Test-Path (Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Modules\Terminal-Icons')
    $items.Add([pscustomobject]@{ Name = 'Terminal-Icons'; Category = 'Addons'; Installed = ($ti7 -and $ti5); Detail = "PS7=$ti7 | PS5.1=$ti5" })

    $t3 = Get-Command 't3.cmd' -ErrorAction SilentlyContinue
    $t3Svc = if ($t3) { (Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('service', 'status')).Output } else { '' }
    $items.Add([pscustomobject]@{ Name = 'T3 Code'; Category = 'Dev'; Installed = ($null -ne $t3); Detail = if ($t3) { if ($t3Svc -match 'installed') { 'Installed + Service' } else { 'CLI Ready' } } else { 'Missing' } })

    $vsc = Test-Path (Join-Path $env:APPDATA 'Code\User\settings.json')
    $vsci = Test-Path (Join-Path $env:APPDATA 'Code - Insiders\User\settings.json')
    $vs18 = (Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\VisualStudio') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '18.0_*' } | Select-Object -First 1)
    $items.Add([pscustomobject]@{ Name = 'VS Code / Insiders'; Category = 'IDEs'; Installed = ($vsc -or $vsci); Detail = "Stable=$vsc | Insiders=$vsci" })
    $items.Add([pscustomobject]@{ Name = 'Visual Studio 18'; Category = 'IDEs'; Installed = ($null -ne $vs18); Detail = if ($vs18) { $vs18.Name } else { 'Not detected' } })

    return $items
}

# ==============================================================================
# 3. INSTALLERS (PREREQUISITES, MSI, WSL, PACKAGES, FONTS)
# ==============================================================================

function Install-WingetPackage {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$DisplayName
    )
    if (-not (Get-Command 'winget.exe' -ErrorAction SilentlyContinue)) {
        Write-SuiteLog "Winget is not available; cannot install $DisplayName ($Id)." 'ERR'
        return $false
    }
    Write-SuiteLog "Installing $DisplayName via winget ($Id)..." 'STEP'
    $res = Invoke-NativeQuiet -FilePath 'winget.exe' -Arguments @('install', '--id', $Id, '-e', '--source', 'winget', '--accept-package-agreements', '--accept-source-agreements')
    if ($res.ExitCode -eq 0 -or $res.Output -match 'already installed') {
        Refresh-SessionPath
        Write-SuiteLog "$DisplayName ready." 'OK'
        return $true
    }
    Write-SuiteLog "$DisplayName winget output: $($res.Output)" 'WARN'
    return $false
}

function Install-PowerShell7Msi {
    if (Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue) {
        $ver = (& pwsh.exe -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>$null)
        Write-SuiteLog "PowerShell 7 already installed (v$ver)." 'OK'
        return $true
    }

    Write-SuiteLog 'Resolving latest stable PowerShell 7 x64 MSI from GitHub...' 'STEP'
    $msiUrl = $null
    $msiName = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases?per_page=10' -Headers @{ 'User-Agent' = 'ProTerminalSetup' }
        foreach ($rel in $releases) {
            if ($rel.prerelease) { continue }
            $asset = $rel.assets | Where-Object { $_.name -match '^PowerShell-.*-win-x64\.msi$' } | Select-Object -First 1
            if ($asset) {
                $msiUrl = $asset.browser_download_url
                $msiName = $asset.name
                break
            }
        }
    } catch {
        Write-SuiteLog "GitHub API lookup failed: $($_.Exception.Message)" 'WARN'
    }

    if ($msiUrl) {
        $tmpMsi = Join-Path $env:TEMP $msiName
        try {
            Write-SuiteLog "Downloading $msiName..." 'STEP'
            Invoke-WebRequest -Uri $msiUrl -OutFile $tmpMsi -UseBasicParsing
            $msiArgs = "/i `"$tmpMsi`" /qn /norestart ADD_EXPLORER_CONTEXT_MENU_OPENPOWERSHELL=1 ADD_FILE_CONTEXT_MENU_RUNPOWERSHELL=1 ENABLE_PSREMOTING=1 REGISTER_MANIFEST=1"
            $rc = Invoke-ElevatedCommand -FilePath 'msiexec.exe' -ArgumentList $msiArgs
            Remove-Item -Path $tmpMsi -Force -ErrorAction SilentlyContinue
            Refresh-SessionPath
            if ($rc -eq 0 -or $rc -eq 3010) {
                Write-SuiteLog "Installed $msiName successfully (exit $rc)." 'OK'
                return $true
            }
            Write-SuiteLog "msiexec exited with code $rc; falling back to winget." 'WARN'
        } catch {
            Write-SuiteLog "MSI install error: $($_.Exception.Message); falling back to winget." 'WARN'
        }
    }

    return (Install-WingetPackage -Id 'Microsoft.PowerShell' -DisplayName 'PowerShell 7')
}

function Enable-WslPrerequisite {
    $state = Get-WslState
    if ($state.FeatureReady) {
        Write-SuiteLog "WSL2 platform already active ($($state.ServiceName))." 'OK'
        return @{ NeedsReboot = (Test-PendingReboot); Ready = $true }
    }

    Write-SuiteLog 'WSL platform is not active. Enabling Microsoft-Windows-Subsystem-Linux & VirtualMachinePlatform...' 'STEP'
    $cmdScript = 'dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart & dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart & wsl --set-default-version 2'
    $rc = Invoke-ElevatedCommand -FilePath 'cmd.exe' -ArgumentList "/c $cmdScript"
    $reboot = ($rc -eq 3010) -or (Test-PendingReboot)

    if ($reboot -or -not (Get-WslState).FeatureReady) {
        Write-Utf8File -Path $script:ResumeFlag -Content ((Get-Date).ToString('o'))
        Write-SuiteLog 'WSL Windows features enabled. A system RESTART is required before continuing WSL/Kali setup.' 'WARN'
        return @{ NeedsReboot = $true; Ready = $false }
    }

    Write-SuiteLog 'WSL2 platform enabled.' 'OK'
    return @{ NeedsReboot = $false; Ready = $true }
}

function Install-KaliDistro {
    $state = Get-WslState
    if (-not $state.FeatureReady) {
        Write-SuiteLog 'WSL platform is not ready yet. Enable WSL and restart first.' 'WARN'
        return $false
    }
    if ($state.HasKali) {
        Write-SuiteLog 'kali-linux WSL distro is already installed.' 'OK'
        return $true
    }
    Write-SuiteLog 'Installing kali-linux WSL distribution...' 'STEP'
    $kRes = Invoke-NativeQuiet -FilePath 'wsl.exe' -Arguments @('--install', '-d', 'kali-linux', '--no-launch')
    if ($kRes.Output) { Write-SuiteLog $kRes.Output 'INFO' }
    $after = Get-WslState
    if ($after.HasKali) {
        Write-SuiteLog 'kali-linux installed. Launch it once if prompted to create your Linux username.' 'OK'
        return $true
    }
    Write-SuiteLog 'kali-linux install triggered; complete initial Linux user setup if prompted.' 'WARN'
    return $false
}

function Install-AllPrerequisites {
    Write-SuiteLog '=== Running Prerequisite Installation ===' 'STEP'
    [void](Install-PowerShell7Msi)

    if (-not (Get-Command 'wt.exe' -ErrorAction SilentlyContinue)) {
        [void](Install-WingetPackage -Id 'Microsoft.WindowsTerminal' -DisplayName 'Windows Terminal')
    } else { Write-SuiteLog 'Windows Terminal already installed.' 'OK' }

    if (-not (Get-Command 'git.exe' -ErrorAction SilentlyContinue)) {
        [void](Install-WingetPackage -Id 'Git.Git' -DisplayName 'Git for Windows')
    } else { Write-SuiteLog 'Git for Windows already installed.' 'OK' }

    if (-not (Get-RealGhExe)) {
        [void](Install-WingetPackage -Id 'GitHub.cli' -DisplayName 'GitHub CLI')
    } else { Write-SuiteLog 'GitHub CLI already installed.' 'OK' }

    $wslRes = Enable-WslPrerequisite
    if ($wslRes.NeedsReboot) {
        return $wslRes
    }
    [void](Install-KaliDistro)
    return $wslRes
}

function Install-EnginesAndFonts {
    param(
        [bool]$InstallEngines = $true,
        [bool]$InstallFonts = $true,
        [bool]$InstallAddons = $true
    )
    Write-SuiteLog '=== Installing Terminal Engines, Addons & Nerd Fonts ===' 'STEP'

    if ($InstallEngines) {
        if (-not (Get-Command 'oh-my-posh.exe' -ErrorAction SilentlyContinue)) {
            [void](Install-WingetPackage -Id 'JanDeDobbeleer.OhMyPosh' -DisplayName 'Oh My Posh')
        } else { Write-SuiteLog 'Oh My Posh already installed.' 'OK' }

        if (-not (Get-Command 'starship.exe' -ErrorAction SilentlyContinue)) {
            [void](Install-WingetPackage -Id 'Starship.Starship' -DisplayName 'Starship')
        } else { Write-SuiteLog 'Starship already installed.' 'OK' }

        $clinkExe = Get-ClinkExePath
        if (-not $clinkExe) {
            [void](Install-WingetPackage -Id 'chrisant996.Clink' -DisplayName 'Clink')
            $clinkExe = Get-ClinkExePath
        } else { Write-SuiteLog 'Clink already installed.' 'OK' }

        if ($clinkExe) {
            $clinkDir = Split-Path -Parent $clinkExe
            Add-UserPathEntry -Dir $clinkDir
            $ccDir = Join-Path $env:LOCALAPPDATA 'clink\clink-completions'
            if (-not (Test-Path $ccDir) -and (Get-Command 'git.exe' -ErrorAction SilentlyContinue)) {
                Write-SuiteLog 'Cloning clink-completions...' 'STEP'
                [void](Invoke-NativeQuiet -FilePath 'git.exe' -Arguments @('clone', '--depth', '1', 'https://github.com/vladimir-kotikov/clink-completions.git', $ccDir))
            }
            if (Test-Path $ccDir) {
                [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('installscripts', $ccDir))
            }
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('autorun', 'install'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'autosuggest.enable', 'true'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'autosuggest.inline', 'true'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'autosuggest.hint', 'true'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'autosuggest.strategy', 'match_prev_cmd history completion'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'history.dupe_mode', 'add'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'color.suggestion', 'sgr 38;5;244'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'cmd.get_errorlevel', 'true'))
            [void](Invoke-NativeQuiet -FilePath $clinkExe -Arguments @('set', 'clink.logo', 'none'))
            Write-SuiteLog 'Clink autosuggest, completions, and clean startup configured.' 'OK'
        }
    }

    if ($InstallFonts -and (Get-Command 'oh-my-posh.exe' -ErrorAction SilentlyContinue)) {
        $jbInstalled = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts', 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction SilentlyContinue | ForEach-Object { $_.PSObject.Properties } | Where-Object { $_.Name -match 'JetBrainsMono NF' } | Select-Object -First 1)
        if (-not $jbInstalled) {
            Write-SuiteLog 'Installing JetBrainsMono Nerd Font via Oh My Posh...' 'STEP'
            [void](Invoke-NativeQuiet -FilePath 'oh-my-posh.exe' -Arguments @('font', 'install', 'JetBrainsMono'))
            Write-SuiteLog 'JetBrainsMono Nerd Font installed.' 'OK'
        } else {
            Write-SuiteLog 'JetBrainsMono Nerd Font already installed.' 'OK'
        }
    }

    if ($InstallAddons) {
        # Terminal-Icons for PS 7 and PS 5.1
        $ti7 = Join-Path $env:USERPROFILE 'Documents\PowerShell\Modules\Terminal-Icons'
        $ti5 = Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Modules\Terminal-Icons'
        if (-not (Test-Path $ti7)) {
            Write-SuiteLog 'Installing Terminal-Icons module from PSGallery...' 'STEP'
            try {
                if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
                    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
                }
                Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction SilentlyContinue
                Install-Module -Name Terminal-Icons -Repository PSGallery -Scope CurrentUser -Force -AllowClobber
            } catch {
                Write-SuiteLog "Terminal-Icons install warning: $($_.Exception.Message)" 'WARN'
            }
        }
        if ((Test-Path $ti7) -and -not (Test-Path $ti5)) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $ti5) -Force | Out-Null
            Copy-Item -Path $ti7 -Destination $ti5 -Recurse -Force
            Get-ChildItem $ti5 -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
        }
        if (Get-Command 'powershell.exe' -ErrorAction SilentlyContinue) {
            [void](Invoke-NativeQuiet -FilePath 'powershell.exe' -Arguments @('-NoProfile', '-Command', 'Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force'))
        }
        if (Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue) {
            [void](Invoke-NativeQuiet -FilePath 'pwsh.exe' -Arguments @('-NoProfile', '-Command', 'Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force'))
        }
        Write-SuiteLog 'Terminal-Icons & ExecutionPolicy configured for PS 7 and PS 5.1.' 'OK'
    }
}

# ==============================================================================
# 4. EMBEDDED THEME & SHELL CONFIGURATION TEMPLATES
# ==============================================================================

function Get-OmpThemeJson {
    param([ValidateSet('tokyo', 'nord', 'dracula', 'gruvbox')][string]$Theme)

    $palettes = @{
        tokyo   = @{ Title = 'PowerShell'; Accent = '#7AA2F7'; Path = '#7DCFFF'; GitOk = '#9ECE6A'; GitDirty = '#E0AF68'; GitBad = '#F7768E'; Proj = '#9D7CD8'; Fw = '#2AC3DE'; Dim = '#565F89'; Icon = '{{ if .WSL }}\uf31b {{ else }}\uf489 {{ end }}' }
        nord    = @{ Title = 'VS Dev PowerShell'; Accent = '#88C0D0'; Path = '#88C0D0'; GitOk = '#A3BE8C'; GitDirty = '#EBCB8B'; GitBad = '#BF616A'; Proj = '#B48EAD'; Fw = '#8FBCBB'; Dim = '#4C566A'; Icon = '{{ if .Env.VSINSTALLDIR }}VS {{ else }}\uf489 {{ end }}' }
        dracula = @{ Title = 'Windows PowerShell'; Accent = '#50FA7B'; Path = '#8BE9FD'; GitOk = '#50FA7B'; GitDirty = '#FFB86C'; GitBad = '#FF5555'; Proj = '#FF79C6'; Fw = '#F1FA8C'; Dim = '#6272A4'; Icon = '\uf489 ' }
        gruvbox = @{ Title = 'PowerShell'; Accent = '#B8BB26'; Path = '#83A598'; GitOk = '#B8BB26'; GitDirty = '#FABD2F'; GitBad = '#FB4934'; Proj = '#D3869B'; Fw = '#8EC07C'; Dim = '#928374'; Icon = '\uf489 ' }
    }
    $p = $palettes[$Theme]

    $obj = [ordered]@{
        '$schema'              = 'https://raw.githubusercontent.com/JanDeDobbeleer/oh-my-posh/main/themes/schema.json'
        version                = 4
        final_space            = $true
        console_title_template = "{{ if .Root }}⚡ {{ end }}{{ if .Segments.Git.RepoName }}{{ .Segments.Git.RepoName }} ({{ .Segments.Git.HEAD }}){{ else }}{{ .Folder }}{{ end }} — $($p.Title)"
        transient_prompt       = [ordered]@{
            background           = 'transparent'
            foreground           = $p.GitOk
            foreground_templates = @("{{ if gt .Code 0 }}$($p.GitBad){{ end }}")
            template             = '❯ '
        }
        blocks                 = @(
            [ordered]@{
                type      = 'prompt'
                alignment = 'left'
                newline   = $true
                segments  = @(
                    [ordered]@{ type = 'root'; style = 'plain'; foreground = $p.GitBad; template = "\uf0e7 admin " },
                    [ordered]@{ type = 'text'; style = 'plain'; foreground = $p.Accent; template = $p.Icon },
                    [ordered]@{
                        type       = 'path'
                        style      = 'plain'
                        foreground = $p.Path
                        options    = [ordered]@{ style = 'agnoster_short'; max_depth = 3; hide_root_location = $false; folder_separator_icon = '/'; home_icon = '~' }
                        template   = "\uf07c {{ .Path }} "
                    },
                    [ordered]@{
                        type                 = 'git'
                        style                = 'plain'
                        foreground           = $p.GitOk
                        foreground_templates = @(
                            "{{ if and (gt .Ahead 0) (gt .Behind 0) }}$($p.GitBad){{ end }}",
                            "{{ if or (.Working.Changed) (.Staging.Changed) }}$($p.GitDirty){{ end }}",
                            "{{ if gt .Ahead 0 }}$($p.Accent){{ end }}"
                        )
                        options              = [ordered]@{ branch_icon = "\uf418 "; github_icon = "\uf09b "; branch_ahead_icon = '↑'; branch_behind_icon = '↓'; branch_gone_icon = '≢'; fetch_status = $true; fetch_upstream_icon = $true; fetch_stash_count = $true }
                        template             = "{{ .UpstreamIcon }}{{ .HEAD }}{{ if .BranchStatus }} {{ .BranchStatus }}{{ end }}{{ if .Working.Changed }} <$($p.GitBad)>!{{ .Working.String }}</>{{ end }}{{ if .Staging.Changed }} <$($p.GitOk)>+{{ .Staging.String }}</>{{ end }}{{ if gt .StashCount 0 }} <$($p.Proj)>\ueb4b{{ .StashCount }}</>{{ end }} "
                    },
                    [ordered]@{ type = 'project'; style = 'plain'; foreground = $p.Proj; template = "{{ if .Version }}\uf487 {{ .Version }} {{ end }}" },
                    [ordered]@{ type = 'text'; style = 'plain'; foreground = $p.Fw; template = '{{ if .Env.POSH_FRAMEWORK }}{{ .Env.POSH_FRAMEWORK }} {{ end }}' },
                    [ordered]@{ type = 'react'; style = 'plain'; foreground = '#61DAFB'; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue7ba {{ .Major }}.{{ .Minor }} " },
                    [ordered]@{ type = 'angular'; style = 'plain'; foreground = $p.GitBad; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue753 {{ .Major }}.{{ .Minor }} " },
                    [ordered]@{ type = 'svelte'; style = 'plain'; foreground = '#FF9E64'; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue697 {{ .Major }}.{{ .Minor }} " },
                    [ordered]@{ type = 'bun'; style = 'plain'; foreground = '#FBF0DF'; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue76f {{ .Full }} " },
                    [ordered]@{ type = 'node'; style = 'plain'; foreground = $p.GitOk; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue718 {{ .Major }}.{{ .Minor }} " },
                    [ordered]@{ type = 'rust'; style = 'plain'; foreground = '#FF9E64'; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue7a8 {{ .Full }} " },
                    [ordered]@{ type = 'python'; style = 'plain'; foreground = $p.GitDirty; options = [ordered]@{ display_mode = 'files'; fetch_virtual_env = $true; cache_duration = '1m' }; template = "\ue73c {{ .Full }}{{ if .Venv }} ({{ .Venv }}){{ end }} " },
                    [ordered]@{ type = 'go'; style = 'plain'; foreground = $p.Path; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue627 {{ .Full }} " },
                    [ordered]@{ type = 'dotnet'; style = 'plain'; foreground = $p.Proj; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue77f {{ .Full }} " },
                    [ordered]@{ type = 'java'; style = 'plain'; foreground = $p.GitBad; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue738 {{ .Full }} " },
                    [ordered]@{ type = 'cmake'; style = 'plain'; foreground = $p.Fw; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue615 {{ .Full }} " },
                    [ordered]@{ type = 'lua'; style = 'plain'; foreground = $p.Accent; options = [ordered]@{ display_mode = 'files'; cache_duration = '1m' }; template = "\ue620 {{ .Full }} " }
                )
            },
            [ordered]@{
                type     = 'rprompt'
                segments = @(
                    [ordered]@{ type = 'status'; style = 'plain'; foreground = $p.GitBad; template = "\uf00d {{ .Code }} " },
                    [ordered]@{ type = 'executiontime'; style = 'plain'; foreground = $p.GitDirty; options = [ordered]@{ threshold = 500; style = 'austin' }; template = "\uf252 {{ .FormattedMs }} " },
                    [ordered]@{ type = 'time'; style = 'plain'; foreground = $p.Dim; options = [ordered]@{ time_format = '15:04' }; template = "\uf017 {{ .CurrentDate | date .Format }}" }
                )
            },
            [ordered]@{
                type      = 'prompt'
                alignment = 'left'
                newline   = $true
                segments  = @(
                    [ordered]@{ type = 'text'; style = 'plain'; foreground = $p.GitOk; foreground_templates = @("{{ if gt .Code 0 }}$($p.GitBad){{ end }}"); template = '❯' }
                )
            }
        )
    }

    $rawJson = $obj | ConvertTo-Json -Depth 10
    # Convert JSON-escaped \uf07c back only where PowerShell double-escaped \\u -> \u
    return ($rawJson -replace '\\\\u', '\u')
}

function Install-PowerShellAndCmdConfigs {
    Write-SuiteLog '=== Configuring PowerShell (OMP) & CMD (Clink + Starship) ===' 'STEP'

    # 1. Oh My Posh themes
    $ompDir = Join-Path $env:USERPROFILE '.config\oh-my-posh'
    $themeMap = @{
        'syntax-linux.omp.json'   = 'tokyo'
        'syntax-nord.omp.json'    = 'nord'
        'syntax-dracula.omp.json' = 'dracula'
        'syntax-gruvbox.omp.json' = 'gruvbox'
    }
    foreach ($file in $themeMap.Keys) {
        Write-Utf8File -Path (Join-Path $ompDir $file) -Content (Get-OmpThemeJson -Theme $themeMap[$file])
    }

    # 2. Shared PowerShell init.ps1 + both $PROFILE files
    $initPs1 = @'
# Shared PowerShell initialization for pwsh (7+), Windows PowerShell (5.1), and VS Developer PowerShell

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom
$OutputEncoding = $utf8NoBom

if (-not $env:POSH_THEMES_PATH) {
    $ompPkg = Get-AppxPackage -Name 'ohmyposh.cli' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ompPkg -and (Test-Path (Join-Path $ompPkg.InstallLocation 'themes'))) {
        $env:POSH_THEMES_PATH = Join-Path $ompPkg.InstallLocation 'themes'
    }
}

$script:PoshFrameworkCache = @{ Path = ''; Stamp = [datetime]::MinValue; Value = '' }

function Format-ShortSemVer([string]$raw) {
    if (-not $raw) { return '' }
    if ($raw -match '(\d+)\.(\d+)') { return "$($Matches[1]).$($Matches[2])" }
    if ($raw -match '(\d+)') { return $Matches[1] }
    return ''
}

function global:Update-PoshFrameworkContext([bool]$originalStatus) {
    $cwd = $PWD.Path
    if (-not $cwd) { $env:POSH_FRAMEWORK = ''; return }

    $pkgPath = Join-Path $cwd 'package.json'
    $cargoPath = Join-Path $cwd 'Cargo.toml'
    $pyPath = Join-Path $cwd 'pyproject.toml'

    $manifestPath = $null
    if ([System.IO.File]::Exists($pkgPath)) { $manifestPath = $pkgPath }
    elseif ([System.IO.File]::Exists($cargoPath)) { $manifestPath = $cargoPath }
    elseif ([System.IO.File]::Exists($pyPath)) { $manifestPath = $pyPath }

    if (-not $manifestPath) {
        $script:PoshFrameworkCache.Path = $cwd; $script:PoshFrameworkCache.Stamp = [datetime]::MinValue; $script:PoshFrameworkCache.Value = ''
        $env:POSH_FRAMEWORK = ''
        return
    }

    $stamp = [System.IO.File]::GetLastWriteTimeUtc($manifestPath)
    if ($script:PoshFrameworkCache.Path -eq $cwd -and $script:PoshFrameworkCache.Stamp -eq $stamp) {
        $env:POSH_FRAMEWORK = $script:PoshFrameworkCache.Value
        return
    }

    $detected = [System.Collections.Generic.List[string]]::new()
    try {
        if ($manifestPath -eq $pkgPath) {
            $json = [System.IO.File]::ReadAllText($pkgPath) | ConvertFrom-Json -ErrorAction Stop
            $allDeps = @{}
            foreach ($prop in @('dependencies', 'devDependencies')) {
                $section = $json.$prop
                if ($section) {
                    foreach ($p in $section.PSObject.Properties) {
                        if (-not $allDeps.ContainsKey($p.Name)) { $allDeps[$p.Name] = [string]$p.Value }
                    }
                }
            }
            $checks = @(
                @{ Key = 'next'; Label = '▲ Next' }, @{ Key = 'nuxt'; Label = '󱄆 Nuxt' },
                @{ Key = 'vue'; Label = '󰡄 Vue' }, @{ Key = 'astro'; Label = ' Astro' },
                @{ Key = 'tailwindcss'; Label = '󱏿 TW' }, @{ Key = 'prisma'; Label = '◭ Prisma' },
                @{ Key = '@prisma/client'; Label = '◭ Prisma' }, @{ Key = 'electron'; Label = '󱀤 Electron' },
                @{ Key = 'vite'; Label = '⚡ Vite' }, @{ Key = '@nestjs/core'; Label = 'NestJS' },
                @{ Key = 'express'; Label = 'Express' }
            )
            $seenLabels = [System.Collections.Generic.HashSet[string]]::new()
            foreach ($item in $checks) {
                if ($allDeps.ContainsKey($item.Key) -and $seenLabels.Add($item.Label)) {
                    $ver = Format-ShortSemVer $allDeps[$item.Key]
                    $detected.Add($(if ($ver) { "$($item.Label) $ver" } else { $item.Label }))
                    if ($detected.Count -ge 2) { break }
                }
            }
        } elseif ($manifestPath -eq $cargoPath) {
            $toml = [System.IO.File]::ReadAllText($cargoPath)
            foreach ($item in @(
                @{ Pattern = '(?m)^\s*tauri\s*='; Label = 'Tauri' },
                @{ Pattern = '(?m)^\s*axum\s*='; Label = 'Axum' },
                @{ Pattern = '(?m)^\s*tokio\s*='; Label = 'Tokio' }
            )) {
                if ($toml -match $item.Pattern) { $detected.Add($item.Label); if ($detected.Count -ge 2) { break } }
            }
        } elseif ($manifestPath -eq $pyPath) {
            $pyToml = [System.IO.File]::ReadAllText($pyPath).ToLowerInvariant()
            if ($pyToml.Contains('fastapi')) { $detected.Add('FastAPI') }
            if ($pyToml.Contains('django')) { $detected.Add('Django') }
            if ($pyToml.Contains('flask')) { $detected.Add('Flask') }
        }
    } catch {}

    $result = ($detected | Select-Object -First 2) -join ' · '
    $script:PoshFrameworkCache.Path = $cwd; $script:PoshFrameworkCache.Stamp = $stamp; $script:PoshFrameworkCache.Value = $result
    $env:POSH_FRAMEWORK = $result
}

$script:WtThemes = [ordered]@{
    tokyo   = @{ Config = 'syntax-linux.omp.json';   Bg = '#1A1B26'; Fg = '#C0CAF5'; Cur = '#7AA2F7' }
    nord    = @{ Config = 'syntax-nord.omp.json';    Bg = '#2E3440'; Fg = '#ECEFF4'; Cur = '#88C0D0' }
    dracula = @{ Config = 'syntax-dracula.omp.json'; Bg = '#1E1F29'; Fg = '#F8F8F2'; Cur = '#BD93F9' }
    gruvbox = @{ Config = 'syntax-gruvbox.omp.json'; Bg = '#1D2021'; Fg = '#EBDBB2'; Cur = '#FE8019' }
}
$script:WtAutoFlag = Join-Path $env:USERPROFILE '.config\powershell\.wt-auto-theme'
$script:WtCurrentTheme = 'tokyo'

function global:wt-theme {
    param([Parameter(Position = 0)][string]$Action = 'list')
    $keys = @($script:WtThemes.Keys)
    switch ($Action.ToLowerInvariant()) {
        'list' { Write-Host "Themes: $($keys -join ', ') | Active: $($script:WtCurrentTheme) | Auto: $(Test-Path $script:WtAutoFlag)" -ForegroundColor Cyan; return }
        'auto' {
            $mode = if ($args.Count -gt 0) { [string]$args[0] } else { 'status' }
            if ($mode -eq 'on') { New-Item -ItemType File -Path $script:WtAutoFlag -Force | Out-Null; Write-Host 'Auto random theme ON' -ForegroundColor Green }
            elseif ($mode -eq 'off') { Remove-Item -Path $script:WtAutoFlag -Force -ErrorAction SilentlyContinue; Write-Host 'Auto random theme OFF' -ForegroundColor Yellow }
            return
        }
        'next' { $idx = [array]::IndexOf($keys, $script:WtCurrentTheme); $Action = $keys[($idx + 1) % $keys.Count] }
        'random' { $Action = (@($keys | Where-Object { $_ -ne $script:WtCurrentTheme }) | Get-Random) }
    }
    $key = $Action.ToLowerInvariant()
    if (-not $script:WtThemes.Contains($key)) { Write-Warning "Unknown theme '$Action'"; return }
    $spec = $script:WtThemes[$key]; $script:WtCurrentTheme = $key
    $ompShell = if ($PSVersionTable.PSVersion.Major -ge 6) { 'pwsh' } else { 'powershell' }
    $ompConfig = Join-Path $env:USERPROFILE ".config\oh-my-posh\$($spec.Config)"
    if (-not [Console]::IsOutputRedirected -and $Host.Name -eq 'ConsoleHost') {
        $esc = [char]27; $bel = [char]7
        [Console]::Write("$esc]10;$($spec.Fg)$bel$esc]11;$($spec.Bg)$bel$esc]12;$($spec.Cur)$bel")
    }
    if ((Get-Command oh-my-posh -ErrorAction SilentlyContinue) -and (Test-Path $ompConfig)) {
        $global:_ompInitialized = $false
        oh-my-posh init $ompShell --config $ompConfig | Invoke-Expression
        New-Alias -Name 'Set-PoshContext' -Value 'Update-PoshFrameworkContext' -Scope Global -Force
    }
}

$defaultTheme = if ($env:VSINSTALLDIR) { 'nord' } elseif ($PSVersionTable.PSVersion.Major -lt 6) { 'dracula' } else { 'tokyo' }
if ((Test-Path $script:WtAutoFlag) -and -not [Console]::IsOutputRedirected -and $Host.Name -eq 'ConsoleHost') {
    $defaultTheme = @($script:WtThemes.Keys) | Get-Random
    $s = $script:WtThemes[$defaultTheme]; $esc = [char]27; $bel = [char]7
    [Console]::Write("$esc]10;$($s.Fg)$bel$esc]11;$($s.Bg)$bel$esc]12;$($s.Cur)$bel")
}
$script:WtCurrentTheme = $defaultTheme
$initialSpec = $script:WtThemes[$defaultTheme]

if (Get-Command oh-my-posh -ErrorAction SilentlyContinue) {
    $ompShell = if ($PSVersionTable.PSVersion.Major -ge 6) { 'pwsh' } else { 'powershell' }
    $ompConfig = Join-Path $env:USERPROFILE ".config\oh-my-posh\$($initialSpec.Config)"
    if (Test-Path $ompConfig) {
        oh-my-posh init $ompShell --config $ompConfig | Invoke-Expression
        New-Alias -Name 'Set-PoshContext' -Value 'Update-PoshFrameworkContext' -Scope Global -Force
    }
}

if (Get-Module -ListAvailable -Name Terminal-Icons) { Import-Module Terminal-Icons -ErrorAction SilentlyContinue }

if (Get-Module -Name PSReadLine) {
    $psrlVersion = (Get-Module -Name PSReadLine).Version
    Set-PSReadLineOption -EditMode Windows -BellStyle None
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    Set-PSReadLineOption -Colors @{ Command = '#7AA2F7'; Parameter = '#9ECE6A'; String = '#E0AF68'; Operator = '#BB9AF7'; Variable = '#7DCFFF'; Number = '#FF9E64'; Comment = '#565F89'; Error = '#F7768E' }
    if ($psrlVersion -ge [version]'2.2.0' -and -not [Console]::IsOutputRedirected -and $Host.Name -eq 'ConsoleHost') {
        try { Set-PSReadLineOption -PredictionSource HistoryAndPlugin -ErrorAction Stop; Set-PSReadLineOption -PredictionViewStyle InlineView -ErrorAction Stop }
        catch { try { Set-PSReadLineOption -PredictionSource History -ErrorAction Stop; Set-PSReadLineOption -PredictionViewStyle InlineView -ErrorAction Stop } catch {} }
        Set-PSReadLineKeyHandler -Key F2 -Function SwitchPredictionView
    }
}

$t3CompName = if ($PSVersionTable.PSVersion.Major -ge 6) { 't3-completions.pwsh.ps1' } else { 't3-completions.powershell.ps1' }
$t3CompPath = Join-Path $env:USERPROFILE ".t3\bin\$t3CompName"
if (Test-Path $t3CompPath) { . $t3CompPath }
'@
    Write-Utf8File -Path (Join-Path $env:USERPROFILE '.config\powershell\init.ps1') -Content $initPs1

    $profileStub = @'
$commonInit = Join-Path $env:USERPROFILE '.config\powershell\init.ps1'
if (Test-Path $commonInit) { . $commonInit }
'@
    Write-Utf8File -Path (Join-Path $env:USERPROFILE 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1') -Content $profileStub
    Write-Utf8File -Path (Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1') -Content $profileStub

    # 3. Starship configs (CMD Catppuccin, VS Gruvbox, Dracula, Nord)
    $starshipCat = @'
"$schema" = "https://starship.rs/config-schema.json"
add_newline = true
command_timeout = 1000
scan_timeout = 50
palette = "catppuccin_mocha"
format = "[╭─](overlay0)$os$directory$git_branch$git_state$git_status$package${env_var.STARSHIP_FRAMEWORK}$bun$nodejs$deno$rust$python$golang$java$dotnet$c$cpp$cmake$lua$docker_context\n[╰─](overlay0)$character"
right_format = "$status$cmd_duration$time"
[palettes.catppuccin_mocha]
rosewater = "#f5e0dc"
mauve = "#cba6f7"
red = "#f38ba8"
peach = "#fab387"
yellow = "#f9e2af"
green = "#a6e3a1"
teal = "#94e2d5"
sky = "#89dceb"
sapphire = "#74c7ec"
blue = "#89b4fa"
lavender = "#b4befe"
text = "#cdd6f4"
overlay0 = "#6c7086"
[os]
disabled = false
style = "sapphire"
format = "[$symbol]($style) "
[os.symbols]
Windows = "󰍲"
[directory]
style = "bold blue"
read_only = " 󰌾"
read_only_style = "red"
truncation_length = 3
truncation_symbol = "…/"
truncate_to_repo = true
home_symbol = "~"
format = "[ $path]($style)[$read_only]($read_only_style) "
[git_branch]
symbol = " "
style = "bold mauve"
format = "on [$symbol$branch]($style) "
[git_status]
style = "yellow"
format = '([$all_status$ahead_behind]($style) )'
[package]
symbol = "󰏗 "
style = "peach"
display_private = true
format = "[$symbol$version]($style) "
[env_var.STARSHIP_FRAMEWORK]
variable = "STARSHIP_FRAMEWORK"
style = "bold sky"
format = "[($env_value )]($style)"
[bun]
symbol = " "
style = "rosewater"
format = "[$symbol$version]($style) "
[nodejs]
symbol = " "
style = "green"
format = "[$symbol$version]($style) "
[rust]
symbol = "󱘗 "
style = "peach"
format = "[$symbol$version]($style) "
[python]
symbol = " "
style = "yellow"
format = '[$symbol$version( \($virtualenv\))]($style) '
[golang]
symbol = " "
style = "sapphire"
format = "[$symbol$version]($style) "
[dotnet]
symbol = " "
style = "lavender"
format = "[$symbol$version]($style) "
[status]
disabled = false
symbol = " "
style = "bold red"
format = "[$symbol$status]($style) "
[cmd_duration]
min_time = 1000
style = "yellow"
format = "[󱦟 $duration]($style) "
[time]
disabled = false
time_format = "%H:%M"
style = "overlay0"
format = "[󰥔 $time]($style)"
[character]
success_symbol = "[λ](bold green)"
error_symbol = "[λ](bold red)"
'@
    Write-Utf8File -Path (Join-Path $env:USERPROFILE '.config\starship.toml') -Content $starshipCat

    $starshipVs = @'
"$schema" = "https://starship.rs/config-schema.json"
add_newline = true
command_timeout = 1000
scan_timeout = 50
palette = "gruvbox_dark"
format = "[┌─](fg0)[VS 18](bold orange) $directory$git_branch$git_state$git_status$package${env_var.STARSHIP_FRAMEWORK}$c$cpp$cmake$dotnet$rust$bun$nodejs$python\n[└─](fg0)$character"
right_format = "$status$cmd_duration$time"
[palettes.gruvbox_dark]
fg0 = "#665c54"
cream = "#ebdbb2"
red = "#fb4934"
green = "#b8bb26"
yellow = "#fabd2f"
blue = "#83a598"
purple = "#d3869b"
aqua = "#8ec07c"
orange = "#fe8019"
gray = "#928374"
[directory]
style = "bold blue"
truncation_length = 3
truncation_symbol = "…/"
truncate_to_repo = true
format = "[ $path]($style) "
[git_branch]
symbol = " "
style = "bold purple"
format = "[$symbol$branch]($style) "
[git_status]
style = "yellow"
format = '([$all_status$ahead_behind]($style) )'
[package]
symbol = "󰏗 "
style = "orange"
display_private = true
format = "[$symbol$version]($style) "
[env_var.STARSHIP_FRAMEWORK]
variable = "STARSHIP_FRAMEWORK"
style = "bold aqua"
format = "[($env_value )]($style)"
[c]
symbol = " "
style = "blue"
format = "[$symbol$version]($style) "
[cpp]
symbol = " "
style = "blue"
format = "[$symbol$version]($style) "
[cmake]
symbol = " "
style = "aqua"
format = "[$symbol$version]($style) "
[dotnet]
symbol = " "
style = "purple"
format = "[$symbol$version]($style) "
[rust]
symbol = "󱘗 "
style = "orange"
format = "[$symbol$version]($style) "
[status]
disabled = false
symbol = " "
style = "bold red"
format = "[$symbol$status]($style) "
[cmd_duration]
min_time = 1000
style = "yellow"
format = "[󱦟 $duration]($style) "
[time]
disabled = false
time_format = "%H:%M"
style = "gray"
format = "[󰥔 $time]($style)"
[character]
success_symbol = "[➜](bold green)"
error_symbol = "[➜](bold red)"
'@
    Write-Utf8File -Path (Join-Path $env:USERPROFILE '.config\starship-vs.toml') -Content $starshipVs
    $starshipDracula = ($starshipCat -replace 'palette = "catppuccin_mocha"', 'palette = "dracula"' -replace '\[palettes\.catppuccin_mocha\]', "[palettes.dracula]`ndim = `"#6272a4`"`ncyan = `"#8be9fd`"`npink = `"#ff79c6`"`norange = `"#ffb86c`"`nfg = `"#f8f8f2`"" -replace 'rosewater = "#f5e0dc"', 'rosewater = "#f8f8f2"' -replace 'mauve = "#cba6f7"', 'mauve = "#bd93f9"' -replace 'red = "#f38ba8"', 'red = "#ff5555"' -replace 'peach = "#fab387"', 'peach = "#ffb86c"' -replace 'yellow = "#f9e2af"', 'yellow = "#f1fa8c"' -replace 'green = "#a6e3a1"', 'green = "#50fa7b"' -replace 'blue = "#89b4fa"', 'blue = "#8be9fd"' -replace 'sky = "#89dceb"', 'sky = "#ff79c6"' -replace 'sapphire = "#74c7ec"', 'sapphire = "#bd93f9"' -replace 'lavender = "#b4befe"', 'lavender = "#bd93f9"' -replace 'overlay0 = "#6c7086"', 'overlay0 = "#6272a4"' -replace '\[λ\]', '[⚡]')
    $starshipNord = ($starshipCat -replace 'palette = "catppuccin_mocha"', 'palette = "nord"' -replace '\[palettes\.catppuccin_mocha\]', '[palettes.nord]' -replace 'rosewater = "#f5e0dc"', 'rosewater = "#eceff4"' -replace 'mauve = "#cba6f7"', 'mauve = "#b48ead"' -replace 'red = "#f38ba8"', 'red = "#bf616a"' -replace 'peach = "#fab387"', 'peach = "#d08770"' -replace 'yellow = "#f9e2af"', 'yellow = "#ebcb8b"' -replace 'green = "#a6e3a1"', 'green = "#a3be8c"' -replace 'blue = "#89b4fa"', 'blue = "#88c0d0"' -replace 'sky = "#89dceb"', 'sky = "#8fbcbb"' -replace 'sapphire = "#74c7ec"', 'sapphire = "#81a1c1"' -replace 'lavender = "#b4befe"', 'lavender = "#b48ead"' -replace 'overlay0 = "#6c7086"', 'overlay0 = "#4c566a"' -replace '\[λ\]', '[➜]')
    Write-Utf8File -Path (Join-Path $env:USERPROFILE '.config\starship-dracula.toml') -Content $starshipDracula
    Write-Utf8File -Path (Join-Path $env:USERPROFILE '.config\starship-nord.toml') -Content $starshipNord

    # 4. Clink starship.lua
    $starshipLua = @'
local cached_dir = nil
local cached_framework = ""
local user_home = os.getenv("USERPROFILE") or ""

local wt_themes = {
    catppuccin = { cfg = user_home .. "\\.config\\starship.toml",         bg = "#1E1E2E", fg = "#CDD6F4", cur = "#CBA6F7" },
    gruvbox    = { cfg = user_home .. "\\.config\\starship-vs.toml",      bg = "#1D2021", fg = "#EBDBB2", cur = "#FE8019" },
    dracula    = { cfg = user_home .. "\\.config\\starship-dracula.toml", bg = "#1E1F29", fg = "#F8F8F2", cur = "#BD93F9" },
    nord       = { cfg = user_home .. "\\.config\\starship-nord.toml",    bg = "#2E3440", fg = "#ECEFF4", cur = "#88C0D0" }
}
local wt_order = { "catppuccin", "gruvbox", "dracula", "nord" }
local active_theme = os.getenv("VSINSTALLDIR") and "gruvbox" or "catppuccin"

local function apply_cmd_theme(name, send_osc)
    local spec = wt_themes[name]
    if not spec then return false end
    active_theme = name
    os.setenv("STARSHIP_CONFIG", spec.cfg)
    if send_osc and clink and clink.print then
        clink.print("\27]10;" .. spec.fg .. "\7\27]11;" .. spec.bg .. "\7\27]12;" .. spec.cur .. "\7", NONL)
    end
    return true
end
apply_cmd_theme(active_theme, false)

local function clean_ver(v)
    if not v or v == "" then return "" end
    local major, minor = v:match("(%d+)%.(%d+)")
    if major and minor then return major .. "." .. minor end
    return v:match("(%d+)") or ""
end

local function detect_pkg_json(path)
    local f = io.open(path, "r")
    if not f then return "" end
    local content = f:read("*a"); f:close()
    if not content or content == "" then return "" end
    local parts, seen = {}, {}
    local checks = {
        { key = '"next"', label = "▲ Next" }, { key = '"@sveltejs/kit"', label = " SvelteKit" },
        { key = '"svelte"', label = " Svelte" }, { key = '"vue"', label = "󰡄 Vue" },
        { key = '"astro"', label = " Astro" }, { key = '"react"', label = " React" },
        { key = '"tailwindcss"', label = "󱏿 TW" }, { key = '"prisma"', label = "◭ Prisma" },
        { key = '"@prisma/client"', label = "◭ Prisma" }, { key = '"vite"', label = "⚡ Vite" }
    }
    for _, item in ipairs(checks) do
        local ver = content:match(item.key .. '%s*:%s*"([^"]+)"')
        if ver and not seen[item.label] then
            seen[item.label] = true
            local sv = clean_ver(ver)
            table.insert(parts, sv ~= "" and (item.label .. " " .. sv) or item.label)
            if #parts >= 2 then break end
        end
    end
    return table.concat(parts, " · ")
end

local function update_framework_env()
    local cwd = os.getcwd()
    if cwd == cached_dir then
        os.setenv("STARSHIP_FRAMEWORK", cached_framework ~= "" and cached_framework or nil)
        return
    end
    cached_dir = cwd
    local fw = detect_pkg_json(cwd .. "\\package.json")
    cached_framework = fw
    os.setenv("STARSHIP_FRAMEWORK", fw ~= "" and fw or nil)
end

clink.onendedit(function () cached_dir = nil end)

if clink.onfilterinput then
    clink.onfilterinput(function (text)
        local cmd, arg = text:match("^%s*(wt%-theme)%s*(%S*)%s*$")
        if not cmd then return end
        local target = (arg or ""):lower()
        if target == "" or target == "list" then
            print("Available CMD themes: catppuccin, gruvbox, dracula, nord | Active: " .. active_theme)
            return "", false
        elseif target == "next" then
            for i, k in ipairs(wt_order) do
                if k == active_theme then target = wt_order[(i % #wt_order) + 1]; break end
            end
        elseif target == "random" then
            local pool = {}
            for _, k in ipairs(wt_order) do if k ~= active_theme then table.insert(pool, k) end end
            math.randomseed(os.time()); target = pool[math.random(#pool)]
        end
        if apply_cmd_theme(target, true) then print("Switched CMD tab theme to: " .. target)
        else print("Unknown theme '" .. target .. "'") end
        return "", false
    end)
end

function starship_preprompt_user_func() update_framework_env() end
if os.getenv("WT_SESSION") and os.getenv("TERM") == "dumb" then os.setenv("TERM", "xterm-256color") end
if os.execute then os.execute("chcp 65001 >nul 2>nul") end
load(io.popen('starship init cmd'):read("*a"))()
'@
    Write-Utf8File -Path (Join-Path $env:LOCALAPPDATA 'clink\starship.lua') -Content $starshipLua
    Write-SuiteLog 'PowerShell and CMD custom themes/scripts written.' 'OK'
}

function Install-WindowsTerminalConfig {
    Write-SuiteLog '=== Configuring Windows Terminal Acrylic & Per-Profile Themes ===' 'STEP'
    $wtCandidates = @(
        (Get-ChildItem "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json')
    ) | Where-Object { $_ -and (Test-Path $_) }
    $wtPath = $wtCandidates | Select-Object -First 1
    if (-not $wtPath) {
        Write-SuiteLog 'Windows Terminal settings.json not found; launch Windows Terminal once first.' 'WARN'
        return
    }

    $cfg = Get-Content -Path $wtPath -Raw | ConvertFrom-Json
    if (-not $cfg.PSObject.Properties['profiles']) { $cfg | Add-Member -NotePropertyName profiles -NotePropertyValue ([pscustomobject]@{}) -Force }

    $defaults = [pscustomobject]@{
        colorScheme = 'Tokyo Night'
        cursorShape = 'bar'
        font        = [pscustomobject]@{ face = 'JetBrainsMono NF, Nirmala UI'; size = 11 }
        opacity     = 84
        padding     = '10, 12, 10, 12'
        useAcrylic  = $true
    }
    $cfg.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue $defaults -Force

    $profileThemes = @{
        'PowerShell'                        = @{ Scheme = 'Tokyo Night'; Tab = '#7AA2F7' }
        'Windows PowerShell'                = @{ Scheme = 'Dracula'; Tab = '#BD93F9' }
        'Command Prompt'                    = @{ Scheme = 'Catppuccin Mocha'; Tab = '#CBA6F7' }
        'kali-linux'                        = @{ Scheme = 'Kali Cyber'; Tab = '#50FA7B' }
        'Developer Command Prompt for VS 18'= @{ Scheme = 'Gruvbox Material'; Tab = '#FE8019' }
        'Developer PowerShell for VS 18'    = @{ Scheme = 'Nord'; Tab = '#88C0D0' }
    }
    foreach ($prof in $cfg.profiles.list) {
        $pNameProp = $prof.PSObject.Properties['name']
        if ($pNameProp -and $pNameProp.Value -and $profileThemes.ContainsKey($pNameProp.Value)) {
            $t = $profileThemes[$pNameProp.Value]
            $prof | Add-Member -NotePropertyName colorScheme -NotePropertyValue $t.Scheme -Force
            $prof | Add-Member -NotePropertyName tabColor -NotePropertyValue $t.Tab -Force
        }
    }

    $schemes = @(
        [pscustomobject]@{ name='Tokyo Night'; background='#1A1B26'; foreground='#C0CAF5'; cursorColor='#C0CAF5'; selectionBackground='#283457'; black='#15161E'; red='#F7768E'; green='#9ECE6A'; yellow='#E0AF68'; blue='#7AA2F7'; purple='#9D7CD8'; cyan='#7DCFFF'; white='#A9B1D6'; brightBlack='#414868'; brightRed='#F7768E'; brightGreen='#9ECE6A'; brightYellow='#E0AF68'; brightBlue='#7AA2F7'; brightPurple='#BB9AF7'; brightCyan='#7DCFFF'; brightWhite='#C0CAF5' },
        [pscustomobject]@{ name='Catppuccin Mocha'; background='#1E1E2E'; foreground='#CDD6F4'; cursorColor='#F5E0DC'; selectionBackground='#585B70'; black='#45475A'; red='#F38BA8'; green='#A6E3A1'; yellow='#F9E2AF'; blue='#89B4FA'; purple='#CBA6F7'; cyan='#94E2D5'; white='#BAC2DE'; brightBlack='#585B70'; brightRed='#F38BA8'; brightGreen='#A6E3A1'; brightYellow='#F9E2AF'; brightBlue='#89B4FA'; brightPurple='#F5C2E7'; brightCyan='#94E2D5'; brightWhite='#A6ADC8' },
        [pscustomobject]@{ name='Kali Cyber'; background='#0D1117'; foreground='#E6EDF3'; cursorColor='#50FA7B'; selectionBackground='#30363D'; black='#21222C'; red='#FF5555'; green='#50FA7B'; yellow='#F1FA8C'; blue='#8BE9FD'; purple='#BD93F9'; cyan='#8BE9FD'; white='#F8F8F2'; brightBlack='#6272A4'; brightRed='#FF6E6E'; brightGreen='#69FF94'; brightYellow='#FFFFA5'; brightBlue='#A4FFFF'; brightPurple='#FF92DF'; brightCyan='#79DAC8'; brightWhite='#FFFFFF' },
        [pscustomobject]@{ name='Dracula'; background='#1E1F29'; foreground='#F8F8F2'; cursorColor='#F8F8F2'; selectionBackground='#44475A'; black='#21222C'; red='#FF5555'; green='#50FA7B'; yellow='#F1FA8C'; blue='#BD93F9'; purple='#FF79C6'; cyan='#8BE9FD'; white='#F8F8F2'; brightBlack='#6272A4'; brightRed='#FF6E6E'; brightGreen='#69FF94'; brightYellow='#FFFFA5'; brightBlue='#D6ACFF'; brightPurple='#FF92DF'; brightCyan='#A4FFFF'; brightWhite='#FFFFFF' },
        [pscustomobject]@{ name='Gruvbox Material'; background='#1D2021'; foreground='#EBDBB2'; cursorColor='#FE8019'; selectionBackground='#3C3836'; black='#282828'; red='#CC241D'; green='#98971A'; yellow='#D79921'; blue='#458588'; purple='#B16286'; cyan='#689D6A'; white='#A89984'; brightBlack='#928374'; brightRed='#FB4934'; brightGreen='#B8BB26'; brightYellow='#FABD2F'; brightBlue='#83A598'; brightPurple='#D3869B'; brightCyan='#8EC07C'; brightWhite='#EBDBB2' },
        [pscustomobject]@{ name='Nord'; background='#2E3440'; foreground='#D8DEE9'; cursorColor='#88C0D0'; selectionBackground='#434C5E'; black='#3B4252'; red='#BF616A'; green='#A3BE8C'; yellow='#EBCB8B'; blue='#81A1C1'; purple='#B48EAD'; cyan='#88C0D0'; white='#E5E9F0'; brightBlack='#4C566A'; brightRed='#BF616A'; brightGreen='#A3BE8C'; brightYellow='#EBCB8B'; brightBlue='#81A1C1'; brightPurple='#B48EAD'; brightCyan='#8FBCBB'; brightWhite='#ECEFF4' }
    )
    $schemeNames = @($schemes | ForEach-Object { $_.name })
    $existingSchemes = if ($cfg.PSObject.Properties['schemes'] -and $cfg.schemes) {
        @($cfg.schemes | Where-Object { $_.PSObject.Properties['name'] -and ($schemeNames -notcontains $_.name) })
    } else { @() }
    $cfg | Add-Member -NotePropertyName schemes -NotePropertyValue @($existingSchemes + $schemes) -Force

    Write-Utf8File -Path $wtPath -Content ($cfg | ConvertTo-Json -Depth 15)
    Write-SuiteLog "Updated Windows Terminal settings at $wtPath" 'OK'
}

function Install-WslKaliProConfig {
    Write-SuiteLog '=== Configuring WSL Kali Linux (Zsh + Starship + Git) ===' 'STEP'
    $wslState = Get-WslState
    if (-not $wslState.FeatureReady -or -not $wslState.HasKali) {
        Write-SuiteLog 'WSL2 or kali-linux is not ready. Run Prerequisites step first.' 'WARN'
        return
    }

    $scriptBody = @'
set -e
mkdir -p ~/.config ~/.local/bin
touch ~/.hushlogin
if ! command -v starship >/dev/null 2>&1 && [ ! -x ~/.local/bin/starship ]; then
  curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b "$HOME/.local/bin"
fi
cat > ~/.config/starship.toml <<'EOF'
"$schema" = "https://starship.rs/config-schema.json"
add_newline = true
palette = "kali_cyber"
format = "[╭─](dim)$os$directory$git_branch$git_state$git_status$package${env_var.STARSHIP_FRAMEWORK}$bun$nodejs$rust$python$golang$c$cpp$cmake\n[╰─](dim)$character"
right_format = "$status$jobs$cmd_duration$time"
[palettes.kali_cyber]
dim = "#30363d"
green = "#50fa7b"
cyan = "#8be9fd"
purple = "#bd93f9"
pink = "#ff79c6"
yellow = "#f1fa8c"
orange = "#ffb86c"
red = "#ff5555"
slate = "#6272a4"
[os]
disabled = false
style = "bold green"
format = "[$symbol]($style)  "
[os.symbols]
Kali = ""
Linux = ""
[directory]
style = "bold cyan"
truncation_length = 3
truncation_symbol = "…/"
format = "[ $path]($style) "
[git_branch]
symbol = " "
style = "bold purple"
format = "on [$symbol$branch]($style) "
[git_status]
style = "yellow"
format = '([$all_status$ahead_behind]($style) )'
[package]
symbol = "󰏗 "
style = "orange"
display_private = true
format = "[$symbol$version]($style) "
[env_var.STARSHIP_FRAMEWORK]
variable = "STARSHIP_FRAMEWORK"
style = "bold green"
format = "[($env_value )]($style)"
[status]
disabled = false
symbol = " "
style = "bold red"
format = "[$symbol$status]($style) "
[cmd_duration]
min_time = 1000
style = "orange"
format = "[󱦟 $duration]($style) "
[time]
disabled = false
time_format = "%H:%M"
style = "slate"
format = "[󰥔 $time]($style)"
[character]
success_symbol = "[⚡](bold green)"
error_symbol = "[⚡](bold red)"
EOF
cp ~/.config/starship.toml ~/.config/starship-kali.toml
cat > ~/.config/starship-nord.toml <<'EOF'
"$schema" = "https://starship.rs/config-schema.json"
add_newline = true
palette = "nord"
format = "[╭─](dim)$os$directory$git_branch$git_state$git_status$package${env_var.STARSHIP_FRAMEWORK}$bun$nodejs$rust$python$golang$c$cpp$cmake\n[╰─](dim)$character"
right_format = "$status$cmd_duration$time"
[palettes.nord]
dim = "#4c566a"
frost = "#88c0d0"
green = "#a3be8c"
yellow = "#ebcb8b"
orange = "#d08770"
red = "#bf616a"
purple = "#b48ead"
[os]
disabled = false
style = "bold frost"
format = "[$symbol]($style)  "
[os.symbols]
Kali = ""
Linux = ""
[directory]
style = "bold frost"
truncation_length = 3
truncation_symbol = "…/"
format = "[ $path]($style) "
[git_branch]
symbol = " "
style = "bold purple"
format = "[$symbol$branch]($style) "
[git_status]
style = "yellow"
format = '([$all_status$ahead_behind]($style) )'
[package]
symbol = "󰏗 "
style = "purple"
display_private = true
format = "[$symbol$version]($style) "
[env_var.STARSHIP_FRAMEWORK]
variable = "STARSHIP_FRAMEWORK"
style = "bold green"
format = "[($env_value )]($style)"
[status]
disabled = false
symbol = " "
style = "bold red"
format = "[$symbol$status]($style) "
[cmd_duration]
min_time = 1000
style = "yellow"
format = "[󱦟 $duration]($style) "
[time]
disabled = false
time_format = "%H:%M"
style = "dim"
format = "[󰥔 $time]($style)"
[character]
success_symbol = "[❯](bold green)"
error_symbol = "[❯](bold red)"
EOF
cat > ~/.zshrc <<'EOF'
export PATH="$HOME/.local/bin:$PATH"
export LANG="${LANG:-C.UTF-8}"
export LC_ALL="${LC_ALL:-C.UTF-8}"
HISTFILE=~/.zsh_history; HISTSIZE=10000; SAVEHIST=10000
setopt HIST_IGNORE_DUPS HIST_IGNORE_SPACE SHARE_HISTORY AUTO_CD
autoload -Uz compinit && compinit -C
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
if command -v dircolors >/dev/null 2>&1; then
  eval "$(dircolors -b)"
  zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
fi
alias ls='ls --color=auto' ll='ls -lh --color=auto' la='ls -lah --color=auto' gs='git status -sb' cls='clear'
_wt_fw_cache_dir=""
_wt_fw_cache_val=""
_wt_update_framework() {
  if [[ "$PWD" == "$_wt_fw_cache_dir" ]]; then
    [[ -n "$_wt_fw_cache_val" ]] && export STARSHIP_FRAMEWORK="$_wt_fw_cache_val" || unset STARSHIP_FRAMEWORK
    return
  fi
  _wt_fw_cache_dir="$PWD"; _wt_fw_cache_val=""
  if [[ -f package.json ]]; then
    local raw="$(<package.json)"; local -a parts
    [[ "$raw" == *'"next"'* ]] && parts+=("▲ Next")
    [[ "$raw" == *'"react"'* ]] && parts+=(" React")
    [[ "$raw" == *'"tailwindcss"'* ]] && parts+=("󱏿 TW")
    [[ "$raw" == *'"prisma"'* || "$raw" == *'"@prisma/client"'* ]] && parts+=("◭ Prisma")
    [[ "$raw" == *'"svelte"'* ]] && parts+=(" Svelte")
    [[ "$raw" == *'"vue"'* ]] && parts+=("󰡄 Vue")
    [[ "$raw" == *'"vite"'* ]] && parts+=("⚡ Vite")
    _wt_fw_cache_val="${(j: · :)parts[1,2]}"
  elif [[ -f Cargo.toml ]]; then
    local raw="$(<Cargo.toml)"; local -a parts
    [[ "$raw" == *'tauri'* ]] && parts+=("Tauri")
    [[ "$raw" == *'axum'* ]] && parts+=("Axum")
    [[ "$raw" == *'tokio'* ]] && parts+=("Tokio")
    _wt_fw_cache_val="${(j: · :)parts[1,2]}"
  elif [[ -f pyproject.toml ]]; then
    local raw="${$(<pyproject.toml):l}"; local -a parts
    [[ "$raw" == *'fastapi'* ]] && parts+=("FastAPI")
    [[ "$raw" == *'django'* ]] && parts+=("Django")
    [[ "$raw" == *'flask'* ]] && parts+=("Flask")
    _wt_fw_cache_val="${(j: · :)parts[1,2]}"
  fi
  [[ -n "$_wt_fw_cache_val" ]] && export STARSHIP_FRAMEWORK="$_wt_fw_cache_val" || unset STARSHIP_FRAMEWORK
}
autoload -Uz add-zsh-hook && add-zsh-hook precmd _wt_update_framework
_wt_active_theme="kali"
wt-theme() {
  local action="${1:-list}"
  case "$action" in
    list) echo "Available WSL themes: kali, nord | Active: $_wt_active_theme"; return 0 ;;
    next|random) if [[ "$_wt_active_theme" == "kali" ]]; then action="nord"; else action="kali"; fi ;;
  esac
  case "$action" in
    kali) _wt_active_theme="kali"; export STARSHIP_CONFIG="$HOME/.config/starship-kali.toml"; printf '\033]10;#E6EDF3\007\033]11;#0D1117\007\033]12;#50FA7B\007' ;;
    nord) _wt_active_theme="nord"; export STARSHIP_CONFIG="$HOME/.config/starship-nord.toml"; printf '\033]10;#D8DEE9\007\033]11;#2E3440\007\033]12;#88C0D0\007' ;;
    *) echo "Unknown theme '$action'. Try: kali, nord"; return 1 ;;
  esac
}
[[ -f /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] && source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh && ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=244'
[[ -f /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] && source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
if command -v starship >/dev/null 2>&1; then
  [[ -n "$WT_SESSION" && "$TERM" == "dumb" ]] && export TERM="xterm-256color"
  eval "$(starship init zsh)"
fi
EOF
if [ -x "/mnt/c/Program Files/Git/ucrt64/bin/git-credential-manager.exe" ]; then
  git config --global init.defaultBranch main
  git config --global credential.helper '/mnt/c/Program\ Files/Git/ucrt64/bin/git-credential-manager.exe'
fi
cat > ~/.bashrc <<'EOF'
export PATH="$HOME/.local/bin:$PATH"
case $- in *i*) if [ -x /usr/bin/zsh ] && [ -z "$SKIP_ZSH" ] && [ -z "$ZSH_VERSION" ]; then export SHELL=/usr/bin/zsh; exec /usr/bin/zsh -l; fi ;; esac
command -v starship >/dev/null 2>&1 && eval "$(starship init bash)"
EOF
echo "WSL_KALI_READY"
'@
    $prevEA = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        ($scriptBody -replace "`r`n", "`n") | & wsl.exe -d kali-linux -e bash -s 2>&1 | ForEach-Object { Write-SuiteLog "$_" 'INFO' }
    } finally {
        $ErrorActionPreference = $prevEA
    }
    Write-SuiteLog 'WSL Kali Linux configured.' 'OK'
}

function Update-VsCodeInstance {
    param(
        [string]$CliExe,
        [string]$SettingsPath,
        [string]$ThemeExt,
        [string]$IconExt,
        [string]$ThemeName,
        [string]$IconName,
        [string]$TermBg,
        [string]$TermFg,
        [string]$Accent,
        [string]$CursorStyle,
        [bool]$CatppuccinMinimal
    )
    if (-not (Test-Path (Split-Path -Parent $SettingsPath))) {
        Write-SuiteLog "$ThemeName target not found ($SettingsPath), skipping." 'WARN'
        return
    }
    $cli = Get-Command $CliExe -ErrorAction SilentlyContinue
    if ($cli) {
        if ($ThemeExt) { [void](Invoke-NativeQuiet -FilePath $cli.Source -Arguments @('--install-extension', $ThemeExt)) }
        if ($IconExt) { [void](Invoke-NativeQuiet -FilePath $cli.Source -Arguments @('--install-extension', $IconExt)) }
    }
    $obj = if (Test-Path $SettingsPath) {
        (Invoke-StripJsonComments (Get-Content -Path $SettingsPath -Raw)) | ConvertFrom-Json
    } else {
        [pscustomobject]@{}
    }
    $obj | Add-Member -NotePropertyName 'workbench.colorTheme' -NotePropertyValue $ThemeName -Force
    $obj | Add-Member -NotePropertyName 'workbench.iconTheme' -NotePropertyValue $IconName -Force
    if ($CatppuccinMinimal) {
        $obj | Add-Member -NotePropertyName 'catppuccin.workbenchMode' -NotePropertyValue 'minimal' -Force
        $obj | Add-Member -NotePropertyName 'catppuccin.accentColor' -NotePropertyValue 'mauve' -Force
    }
    $obj | Add-Member -NotePropertyName 'editor.fontFamily' -NotePropertyValue 'JetBrainsMono NF, JetBrainsMono Nerd Font, Nirmala UI' -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.fontFamily' -NotePropertyValue 'JetBrainsMono NF, Nirmala UI' -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.fontSize' -NotePropertyValue 14 -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.lineHeight' -NotePropertyValue 1.15 -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.scrollback' -NotePropertyValue 10000 -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.cursorStyle' -NotePropertyValue $CursorStyle -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.smoothScrolling' -NotePropertyValue $true -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.shellIntegration.enabled' -NotePropertyValue $true -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.stickyScroll.enabled' -NotePropertyValue $false -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.tabs.enabled' -NotePropertyValue $true -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.tabs.showActions' -NotePropertyValue 'always' -Force
    $obj | Add-Member -NotePropertyName 'terminal.integrated.profiles.windows' -NotePropertyValue ([pscustomobject]@{
        'PowerShell'     = [pscustomobject]@{ source = 'PowerShell'; icon = 'terminal-powershell'; color = 'terminal.ansiBlue' }
        'Command Prompt' = [pscustomobject]@{ path = @('${env:windir}\System32\cmd.exe'); icon = 'terminal-cmd'; color = 'terminal.ansiMagenta' }
        'WSL Kali'       = [pscustomobject]@{ path = '${env:windir}\System32\wsl.exe'; args = @('-d', 'kali-linux'); icon = 'terminal-linux'; color = 'terminal.ansiGreen' }
        'Git Bash'       = [pscustomobject]@{ source = 'Git Bash'; icon = 'terminal-bash'; color = 'terminal.ansiYellow' }
    }) -Force
    $colors = if ($obj.PSObject.Properties['workbench.colorCustomizations'] -and $obj.'workbench.colorCustomizations') {
        $obj.'workbench.colorCustomizations'
    } else {
        [pscustomobject]@{}
    }
    $colors | Add-Member -NotePropertyName "[$ThemeName]" -NotePropertyValue ([pscustomobject]@{
        'terminal.background'        = $TermBg
        'terminal.foreground'        = $TermFg
        'terminalCursor.foreground'  = $Accent
        'terminal.tab.activeBorder'  = $Accent
    }) -Force
    $obj | Add-Member -NotePropertyName 'workbench.colorCustomizations' -NotePropertyValue $colors -Force

    Write-Utf8File -Path $SettingsPath -Content ($obj | ConvertTo-Json -Depth 15)
    Write-SuiteLog "Updated IDE settings: $SettingsPath ($ThemeName)" 'OK'
}

function Install-IdeTerminals {
    Write-SuiteLog '=== Configuring VS Code, VS Code Insiders & Visual Studio 18 ===' 'STEP'
    Update-VsCodeInstance -CliExe 'code.cmd' -SettingsPath (Join-Path $env:APPDATA 'Code\User\settings.json') -ThemeExt 'enkia.tokyo-night' -IconExt 'PKief.material-icon-theme' -ThemeName 'Tokyo Night' -IconName 'material-icon-theme' -TermBg '#16161E' -TermFg '#C0CAF5' -Accent '#7AA2F7' -CursorStyle 'line' -CatppuccinMinimal $false
    Update-VsCodeInstance -CliExe 'code-insiders.cmd' -SettingsPath (Join-Path $env:APPDATA 'Code - Insiders\User\settings.json') -ThemeExt 'Catppuccin.catppuccin-vsc' -IconExt 'Catppuccin.catppuccin-vsc-icons' -ThemeName 'Catppuccin Mocha' -IconName 'catppuccin-mocha' -TermBg '#181825' -TermFg '#CDD6F4' -Accent '#CBA6F7' -CursorStyle 'underline' -CatppuccinMinimal $true

    $vsDirs = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Microsoft\VisualStudio') -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '18.0_*' }
    foreach ($vsDir in $vsDirs) {
        $vsJson = Join-Path $vsDir.FullName 'settings.json'
        $obj = if (Test-Path $vsJson) {
            (Invoke-StripJsonComments (Get-Content -Path $vsJson -Raw)) | ConvertFrom-Json
        } else { [pscustomobject]@{} }
        $obj | Add-Member -NotePropertyName 'environment.visualExperience.colorTheme' -NotePropertyValue 'dark' -Force
        $obj | Add-Member -NotePropertyName 'environment.visualExperience.editorAppearance' -NotePropertyValue 'dark' -Force
        $obj | Add-Member -NotePropertyName 'environment.visualExperience.useMinimalMode' -NotePropertyValue $true -Force
        $obj | Add-Member -NotePropertyName 'environment.visualExperience.useCompactSpacing' -NotePropertyValue $true -Force
        $obj | Add-Member -NotePropertyName 'environment.visualExperience.enableColorizedOutput' -NotePropertyValue $true -Force
        $obj | Add-Member -NotePropertyName 'environment.tabs.documentTabs.colorization' -NotePropertyValue 'project' -Force
        $obj | Add-Member -NotePropertyName 'environment.tabs.documentTabs.boldSelectedTabs' -NotePropertyValue $true -Force
        $obj | Add-Member -NotePropertyName 'environment.terminal.profiles' -NotePropertyValue @(
            [pscustomobject]@{ displayName = 'Developer PowerShell 7 (Nord)'; location = 'C:\Program Files\PowerShell\7\pwsh.exe'; arguments = '-NoExit -Command "& (Join-Path $env:VSAPPIDDIR ''..\Tools\Launch-VsDevShell.ps1'') -SkipAutomaticLocation"' },
            [pscustomobject]@{ displayName = 'Developer Command Prompt (Gruvbox)'; location = '%WINDIR%\System32\cmd.exe'; arguments = '/k ""%VSAPPIDDIR%..\Tools\VsDevCmd.bat""' },
            [pscustomobject]@{ displayName = 'PowerShell 7 (Tokyo Night)'; location = 'C:\Program Files\PowerShell\7\pwsh.exe'; arguments = '-NoLogo' },
            [pscustomobject]@{ displayName = 'WSL Kali (Zsh)'; location = '%WINDIR%\System32\wsl.exe'; arguments = '-d kali-linux' }
        ) -Force
        Write-Utf8File -Path $vsJson -Content ($obj | ConvertTo-Json -Depth 12)
        Write-SuiteLog "Updated Visual Studio 18 settings: $vsJson" 'OK'
    }
}

function Install-T3AndGitSetup {
    Write-SuiteLog '=== Configuring T3 Code & Git Readiness ===' 'STEP'
    if (Get-Command 'git.exe' -ErrorAction SilentlyContinue) {
        [void](Invoke-NativeQuiet -FilePath 'git.exe' -Arguments @('config', '--global', 'init.defaultBranch', 'main'))
        $ghDir = Join-Path $env:USERPROFILE 'Documents\GitHub'
        if (Test-Path $ghDir) {
            Get-ChildItem $ghDir -Directory | Where-Object { Test-Path (Join-Path $_.FullName '.git') } | ForEach-Object {
                $norm = $_.FullName -replace '\\', '/'
                [void](Invoke-NativeQuiet -FilePath 'git.exe' -Arguments @('config', '--global', '--add', 'safe.directory', $norm))
            }
        }
        Write-SuiteLog 'Git global default branch (main) and safe directories checked.' 'OK'
    }

    $t3 = Get-Command 't3.cmd' -ErrorAction SilentlyContinue
    if ($t3) {
        [Environment]::SetEnvironmentVariable('T3CODE_HOME', (Join-Path $env:USERPROFILE '.t3'), 'User')
        $env:T3CODE_HOME = Join-Path $env:USERPROFILE '.t3'
        $t3Bin = Join-Path $env:USERPROFILE '.t3\bin'
        if (Test-Path $t3Bin) {
            $c7 = Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('--completions', 'pwsh')
            $c5 = Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('--completions', 'powershell')
            Write-Utf8File -Path (Join-Path $t3Bin 't3-completions.pwsh.ps1') -Content $c7.Output
            Write-Utf8File -Path (Join-Path $t3Bin 't3-completions.powershell.ps1') -Content $c5.Output
        }
        $svcRes = Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('service', 'status')
        if ($svcRes.Output -notmatch 'installed') {
            Write-SuiteLog 'Installing T3 Code background service...' 'STEP'
            [void](Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('service', 'install'))
        }
        $ghRepos = Get-ChildItem (Join-Path $env:USERPROFILE 'Documents\GitHub') -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName '.git') }
        foreach ($r in $ghRepos) {
            [void](Invoke-NativeQuiet -FilePath $t3.Source -Arguments @('project', 'add', $r.FullName))
        }
        Write-SuiteLog 'T3 Code service, completions, T3CODE_HOME, and GitHub projects ready.' 'OK'
    } else {
        Write-SuiteLog 'T3 Code CLI (t3.cmd) not found. Install T3Tools.T3Code if needed.' 'WARN'
    }
}

function Invoke-VerificationSuite {
    Write-SuiteLog '=== Running Final Verification Suite ===' 'STEP'
    $report = Get-PrereqReport
    foreach ($item in $report) {
        $lvl = if ($item.Installed) { 'OK' } else { 'WARN' }
        Write-SuiteLog "$($item.Name) [$($item.Category)]: $($item.Detail)" $lvl
    }
    if (Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue) {
        $r7 = (Invoke-NativeQuiet -FilePath 'pwsh.exe' -Arguments @('-NoLogo', '-Command', 'Write-Host "PS7 OK"')).Output.Trim()
        Write-SuiteLog "PowerShell 7 boot check: $r7" 'OK'
    }
    if (Get-Command 'powershell.exe' -ErrorAction SilentlyContinue) {
        $r5 = (Invoke-NativeQuiet -FilePath 'powershell.exe' -Arguments @('-NoLogo', '-Command', 'Write-Host "PS5.1 OK"')).Output.Trim()
        Write-SuiteLog "PowerShell 5.1 boot check: $r5" 'OK'
    }
    if ((Get-WslState).HasKali) {
        $rw = (Invoke-NativeQuiet -FilePath 'wsl.exe' -Arguments @('-d', 'kali-linux', '-e', 'zsh', '-i', '-c', 'echo WSL_ZSH_OK')).Output.Trim()
        Write-SuiteLog "WSL Kali Zsh check: $rw" 'OK'
    }
}

function Start-FourPaneDemo {
    if (-not (Get-Command 'wt.exe' -ErrorAction SilentlyContinue)) {
        Write-SuiteLog 'Windows Terminal (wt.exe) not found.' 'ERR'
        return
    }
    $projA = Join-Path $env:USERPROFILE 'Documents\GitHub'
    if (-not (Test-Path $projA)) { $projA = $env:USERPROFILE }
    $argStr = "-w new new-tab -p `"PowerShell`" -d `"$projA`" `; split-pane -V -p `"Command Prompt`" -d `"$projA`" `; move-focus left `; split-pane -H -p `"kali-linux`" `; move-focus right `; split-pane -H -p `"Windows PowerShell`" -d `"$projA`""
    Start-Process -FilePath 'wt.exe' -ArgumentList $argStr
    Write-SuiteLog 'Launched 4-pane Windows Terminal demo.' 'OK'
}

# ==============================================================================
# 5. CHRIS TITUS WINUTIL-STYLE WPF GUI
# ==============================================================================

function Start-WpfGui {
    if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        Write-SuiteLog 'Relaunching in STA mode for WPF GUI...' 'INFO'
        $exe = (Get-Process -Id $PID).Path
        $target = Get-EffectiveScriptPath
        if ($target) {
            Start-Process -FilePath $exe -ArgumentList "-NoProfile -Sta -ExecutionPolicy Bypass -File `"$target`" -Mode Gui"
            return
        }
    }

    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Windows.Forms

    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ShellForge — Pro Terminal &amp; Dev Suite Installer"
        Height="740" Width="1140" MinHeight="640" MinWidth="960"
        WindowStartupLocation="CenterScreen"
        Background="#11111B" Foreground="#CDD6F4" FontFamily="Segoe UI">
    <Window.Resources>
        <Style TargetType="Button" x:Key="NavBtn">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#BAC2DE"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="14,11"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8" Margin="6,2" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#313244"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="Button" x:Key="ActionBtn">
            <Setter Property="Background" Value="#313244"/>
            <Setter Property="Foreground" Value="#CDD6F4"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="14,9"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#CDD6F4"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="Margin" Value="0,6"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="68"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="195"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <Border Grid.Row="0" Background="#181825" BorderBrush="#313244" BorderThickness="0,0,0,1" Padding="18,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="SHELLFORGE — PRO TERMINAL &amp; DEV SUITE" FontSize="18" FontWeight="Bold" Foreground="#89B4FA"/>
                    <TextBlock Text="PowerShell (OMP)  •  CMD (Clink+Starship)  •  WSL Kali (Zsh)  •  VS Code / Insiders / VS 18  •  T3 Code" FontSize="12" Foreground="#A6ADC8"/>
                </StackPanel>
                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <Border Background="#1E1E2E" CornerRadius="6" Padding="10,5" Margin="4,0">
                        <TextBlock x:Name="TxtAdminBadge" Text="Admin: Checking" FontSize="12" Foreground="#F9E2AF"/>
                    </Border>
                    <Border Background="#1E1E2E" CornerRadius="6" Padding="10,5" Margin="4,0">
                        <TextBlock x:Name="TxtWslBadge" Text="WSL: Checking" FontSize="12" Foreground="#94E2D5"/>
                    </Border>
                    <Button x:Name="BtnExitTop" Content="Exit" Style="{StaticResource ActionBtn}" Background="#45475A" Margin="8,0,0,0"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Main Body -->
        <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="230"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Sidebar Navigation -->
            <Border Grid.Column="0" Background="#181825" BorderBrush="#313244" BorderThickness="0,0,1,0" Padding="8,14">
                <StackPanel>
                    <Button x:Name="NavPrereq" Content="1. Prerequisites Check" Style="{StaticResource NavBtn}"/>
                    <Button x:Name="NavEngines" Content="2. Engines &amp; Nerd Fonts" Style="{StaticResource NavBtn}"/>
                    <Button x:Name="NavThemes" Content="3. Custom Themes &amp; WT" Style="{StaticResource NavBtn}"/>
                    <Button x:Name="NavWslIde" Content="4. WSL Kali &amp; Dev IDEs" Style="{StaticResource NavBtn}"/>
                    <Button x:Name="NavT3Git" Content="5. T3 Code &amp; Git Auth" Style="{StaticResource NavBtn}"/>
                    <Button x:Name="NavFinish" Content="6. Verify &amp; Finish" Style="{StaticResource NavBtn}"/>
                    <Separator Background="#313244" Margin="10,14"/>
                    <Button x:Name="BtnInstallRecommended" Content="Run Full Setup" Style="{StaticResource ActionBtn}" Background="#89B4FA" Foreground="#11111B" Margin="8,4"/>
                    <Button x:Name="BtnInstallSelected" Content="Run Selected Steps" Style="{StaticResource ActionBtn}" Background="#A6E3A1" Foreground="#11111B" Margin="8,4"/>
                </StackPanel>
            </Border>

            <!-- Content Panels -->
            <ScrollViewer Grid.Column="1" Padding="22,16" VerticalScrollBarVisibility="Auto">
                <Grid>
                    <!-- Panel 1: Prerequisites -->
                    <StackPanel x:Name="PanelPrereq" Visibility="Visible">
                        <TextBlock Text="System Prerequisites Audit" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,6"/>
                        <TextBlock Text="Checks PowerShell 7 x64 MSI, Winget, Git, GitHub CLI, Windows Terminal, WSL2 platform, and prompt tools." Foreground="#A6ADC8" Margin="0,0,0,12"/>
                        <StackPanel Orientation="Horizontal" Margin="0,0,0,12">
                            <Button x:Name="BtnRefreshPrereq" Content="Re-Scan Prerequisites" Style="{StaticResource ActionBtn}" Background="#313244" Margin="0,0,8,0"/>
                            <Button x:Name="BtnInstallPrereq" Content="Install Missing Prerequisites (PS7 MSI + Core)" Style="{StaticResource ActionBtn}" Background="#89B4FA" Foreground="#11111B" Margin="0,0,8,0"/>
                            <Button x:Name="BtnEnableWsl" Content="Activate WSL2 Feature" Style="{StaticResource ActionBtn}" Background="#CBA6F7" Foreground="#11111B"/>
                        </StackPanel>
                        <DataGrid x:Name="GridPrereq" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column"
                                  Background="#181825" Foreground="#CDD6F4" RowBackground="#1E1E2E" AlternatingRowBackground="#181825"
                                  BorderBrush="#313244" BorderThickness="1" GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="#313244"
                                  ColumnHeaderHeight="32" RowHeight="28" MaxHeight="310">
                            <DataGrid.ColumnHeaderStyle>
                                <Style TargetType="DataGridColumnHeader">
                                    <Setter Property="Background" Value="#11111B"/>
                                    <Setter Property="Foreground" Value="#89B4FA"/>
                                    <Setter Property="FontWeight" Value="Bold"/>
                                    <Setter Property="Padding" Value="10,4"/>
                                </Style>
                            </DataGrid.ColumnHeaderStyle>
                            <DataGrid.Columns>
                                <DataGridTextColumn Header="Component" Binding="{Binding Name}" Width="190"/>
                                <DataGridTextColumn Header="Category" Binding="{Binding Category}" Width="100"/>
                                <DataGridTextColumn Header="Ready" Binding="{Binding Installed}" Width="70"/>
                                <DataGridTextColumn Header="Details" Binding="{Binding Detail}" Width="*"/>
                            </DataGrid.Columns>
                        </DataGrid>
                    </StackPanel>

                    <!-- Panel 2: Engines & Fonts -->
                    <StackPanel x:Name="PanelEngines" Visibility="Collapsed">
                        <TextBlock Text="Prompt Engines, Clink &amp; Nerd Fonts" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,8"/>
                        <Border Background="#181825" CornerRadius="10" Padding="16" BorderBrush="#313244" BorderThickness="1">
                            <StackPanel>
                                <CheckBox x:Name="ChkEngines" IsChecked="True" Content="Install Oh My Posh, Starship, Clink + clink-completions (inline autosuggest ON, logo hidden)"/>
                                <CheckBox x:Name="ChkFonts" IsChecked="True" Content="Install full JetBrainsMono Nerd Font family (via Oh My Posh) + configure Nirmala UI Bangla fallback"/>
                                <CheckBox x:Name="ChkAddons" IsChecked="True" Content="Install Terminal-Icons (PS 7 &amp; PS 5.1) + configure PSReadLine &amp; RemoteSigned ExecutionPolicy"/>
                            </StackPanel>
                        </Border>
                    </StackPanel>

                    <!-- Panel 3: Custom Themes & WT -->
                    <StackPanel x:Name="PanelThemes" Visibility="Collapsed">
                        <TextBlock Text="Custom Minimal Themes &amp; Windows Terminal" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,8"/>
                        <Border Background="#181825" CornerRadius="10" Padding="16" BorderBrush="#313244" BorderThickness="1">
                            <StackPanel>
                                <CheckBox x:Name="ChkShellConfigs" IsChecked="True" Content="Deploy PowerShell OMP themes (Tokyo/Nord/Dracula/Gruvbox), Starship TOMLs, Clink Lua &amp; wt-theme switcher"/>
                                <CheckBox x:Name="ChkWinTerm" IsChecked="True" Content="Configure Windows Terminal (Acrylic Opacity 84%, 6 Color Schemes, per-profile Tab Colors &amp; Fonts)"/>
                            </StackPanel>
                        </Border>
                    </StackPanel>

                    <!-- Panel 4: WSL & IDEs -->
                    <StackPanel x:Name="PanelWslIde" Visibility="Collapsed">
                        <TextBlock Text="WSL Kali Linux &amp; IDE Terminals" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,8"/>
                        <Border Background="#181825" CornerRadius="10" Padding="16" BorderBrush="#313244" BorderThickness="1">
                            <StackPanel>
                                <CheckBox x:Name="ChkWslKali" IsChecked="True" Content="Configure WSL Kali (Starship + Zsh 5.9 + zsh-autosuggestions + zsh-syntax-highlighting + hushlogin)"/>
                                <CheckBox x:Name="ChkIdes" IsChecked="True" Content="Configure VS Code (Tokyo Night), VS Code Insiders (Catppuccin Mocha), and Visual Studio 18 (4 Dev Terminals)"/>
                            </StackPanel>
                        </Border>
                    </StackPanel>

                    <!-- Panel 5: T3 & Git -->
                    <StackPanel x:Name="PanelT3Git" Visibility="Collapsed">
                        <TextBlock Text="T3 Code, Git &amp; Account Auth Readiness" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,8"/>
                        <Border Background="#181825" CornerRadius="10" Padding="16" BorderBrush="#313244" BorderThickness="1" Margin="0,0,0,12">
                            <StackPanel>
                                <CheckBox x:Name="ChkT3Git" IsChecked="True" Content="Configure T3 Code globally (T3CODE_HOME, service install, PowerShell completions, GitHub repos) + Git safe.directory"/>
                            </StackPanel>
                        </Border>
                        <TextBlock Text="Interactive Account Logins (opens terminal window for OAuth):" Foreground="#A6ADC8" Margin="0,0,0,8"/>
                        <StackPanel Orientation="Horizontal">
                            <Button x:Name="BtnAuthGh" Content="Launch gh auth login" Style="{StaticResource ActionBtn}" Background="#313244" Margin="0,0,8,0"/>
                            <Button x:Name="BtnAuthClaude" Content="Launch claude auth login" Style="{StaticResource ActionBtn}" Background="#313244" Margin="0,0,8,0"/>
                            <Button x:Name="BtnAuthCodex" Content="Launch codex login" Style="{StaticResource ActionBtn}" Background="#313244"/>
                        </StackPanel>
                    </StackPanel>

                    <!-- Panel 6: Verify & Finish -->
                    <StackPanel x:Name="PanelFinish" Visibility="Collapsed">
                        <TextBlock Text="Verify, Test &amp; Finish" FontSize="17" FontWeight="Bold" Foreground="#CDD6F4" Margin="0,0,0,8"/>
                        <TextBlock Text="Run verification checks across PS 7, PS 5.1, CMD Clink, and WSL Zsh, or launch a 4-pane Windows Terminal demo." Foreground="#A6ADC8" Margin="0,0,0,14"/>
                        <StackPanel Orientation="Horizontal">
                            <Button x:Name="BtnVerifyNow" Content="Run Full Verification" Style="{StaticResource ActionBtn}" Background="#89B4FA" Foreground="#11111B" Margin="0,0,10,0"/>
                            <Button x:Name="BtnLaunch4Pane" Content="Launch 4-Pane Demo" Style="{StaticResource ActionBtn}" Background="#CBA6F7" Foreground="#11111B" Margin="0,0,10,0"/>
                            <Button x:Name="BtnRestartPc" Content="Restart PC Now" Style="{StaticResource ActionBtn}" Background="#F38BA8" Foreground="#11111B" Margin="0,0,10,0"/>
                            <Button x:Name="BtnExitFinish" Content="Finish &amp; Exit" Style="{StaticResource ActionBtn}" Background="#A6E3A1" Foreground="#11111B"/>
                        </StackPanel>
                    </StackPanel>
                </Grid>
            </ScrollViewer>
        </Grid>

        <!-- Bottom Live Console & Progress -->
        <Border Grid.Row="2" Background="#181825" BorderBrush="#313244" BorderThickness="0,1,0,0" Padding="14,10">
            <Grid>
                <Grid.RowDefinitions>
                    <RowDefinition Height="24"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <Grid Grid.Row="0" Margin="0,0,0,6">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="260"/>
                    </Grid.ColumnDefinitions>
                    <TextBlock x:Name="TxtStatus" Text="Ready. Select modules or click 'Run Full Setup'." FontSize="12.5" Foreground="#A6E3A1" VerticalAlignment="Center"/>
                    <ProgressBar x:Name="ProgressBarMain" Grid.Column="1" Height="12" Minimum="0" Maximum="100" Value="0" Background="#313244" Foreground="#89B4FA" BorderThickness="0"/>
                </Grid>
                <TextBox x:Name="TxtLog" Grid.Row="1" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                         Background="#11111B" Foreground="#BAC2DE" BorderBrush="#313244" BorderThickness="1"
                         FontFamily="Consolas" FontSize="12" Padding="8"/>
            </Grid>
        </Border>
    </Grid>
</Window>
'@

    $reader = New-Object System.Xml.XmlNodeReader $xaml
    $win = [Windows.Markup.XamlReader]::Load($reader)

    $ctrl = @{}
    foreach ($n in @('TxtAdminBadge','TxtWslBadge','BtnExitTop','NavPrereq','NavEngines','NavThemes','NavWslIde','NavT3Git','NavFinish',
        'BtnInstallRecommended','BtnInstallSelected','PanelPrereq','PanelEngines','PanelThemes','PanelWslIde','PanelT3Git','PanelFinish',
        'BtnRefreshPrereq','BtnInstallPrereq','BtnEnableWsl','GridPrereq','ChkEngines','ChkFonts','ChkAddons','ChkShellConfigs','ChkWinTerm',
        'ChkWslKali','ChkIdes','ChkT3Git','BtnAuthGh','BtnAuthClaude','BtnAuthCodex','BtnVerifyNow','BtnLaunch4Pane','BtnRestartPc',
        'BtnExitFinish','TxtStatus','ProgressBarMain','TxtLog')) {
        $ctrl[$n] = $win.FindName($n)
    }

    $panels = @($ctrl['PanelPrereq'], $ctrl['PanelEngines'], $ctrl['PanelThemes'], $ctrl['PanelWslIde'], $ctrl['PanelT3Git'], $ctrl['PanelFinish'])
    $navs = @($ctrl['NavPrereq'], $ctrl['NavEngines'], $ctrl['NavThemes'], $ctrl['NavWslIde'], $ctrl['NavT3Git'], $ctrl['NavFinish'])

    $showPanel = {
        param($targetPanel, $activeNav)
        foreach ($p in $panels) { $p.Visibility = [System.Windows.Visibility]::Collapsed }
        foreach ($b in $navs) { $b.Background = [System.Windows.Media.Brushes]::Transparent }
        $targetPanel.Visibility = [System.Windows.Visibility]::Visible
        $activeNav.Background = ([System.Windows.Media.BrushConverter]::new()).ConvertFromString('#313244')
    }
    & $showPanel $ctrl['PanelPrereq'] $ctrl['NavPrereq']

    $ctrl['NavPrereq'].Add_Click({ & $showPanel $ctrl['PanelPrereq'] $ctrl['NavPrereq'] })
    $ctrl['NavEngines'].Add_Click({ & $showPanel $ctrl['PanelEngines'] $ctrl['NavEngines'] })
    $ctrl['NavThemes'].Add_Click({ & $showPanel $ctrl['PanelThemes'] $ctrl['NavThemes'] })
    $ctrl['NavWslIde'].Add_Click({ & $showPanel $ctrl['PanelWslIde'] $ctrl['NavWslIde'] })
    $ctrl['NavT3Git'].Add_Click({ & $showPanel $ctrl['PanelT3Git'] $ctrl['NavT3Git'] })
    $ctrl['NavFinish'].Add_Click({ & $showPanel $ctrl['PanelFinish'] $ctrl['NavFinish'] })

    $refreshPrereqs = {
        $ctrl['TxtAdminBadge'].Text = if (Test-IsAdmin) { 'Admin: YES' } else { 'Admin: Standard (UAC on demand)' }
        $ws = Get-WslState
        $ctrl['TxtWslBadge'].Text = if ($ws.HasKali) { 'WSL: Kali Ready' } elseif ($ws.FeatureReady) { 'WSL: Feature Ready' } else { 'WSL: Needs Enable' }
        $ctrl['GridPrereq'].ItemsSource = @(Get-PrereqReport)
    }
    $win.Add_ContentRendered({
        $win.Dispatcher.Invoke([Action]{ & $refreshPrereqs }, [System.Windows.Threading.DispatcherPriority]::Background)
    })

    $script:LogSink = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $script:SyncState = [hashtable]::Synchronized(@{ NeedsReboot = $false })
    $script:BgWorker = $null

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $msg = $null
        $added = $false
        while ($script:LogSink.TryDequeue([ref]$msg)) {
            $ctrl['TxtLog'].AppendText("$msg`r`n")
            $added = $true
        }
        if ($added) { $ctrl['TxtLog'].ScrollToEnd() }
        if ($script:BgWorker -and $script:BgWorker.Handle.IsCompleted) {
            try { $script:BgWorker.PS.EndInvoke($script:BgWorker.Handle) | Out-Null }
            catch { $ctrl['TxtLog'].AppendText("[ERR] $($_.Exception.Message)`r`n") }
            $script:BgWorker.PS.Dispose()
            $script:BgWorker = $null
            $ctrl['ProgressBarMain'].IsIndeterminate = $false
            $ctrl['ProgressBarMain'].Value = 100
            $ctrl['TxtStatus'].Text = 'Operation complete.'
            & $refreshPrereqs
            if ($script:SyncState.NeedsReboot) {
                $script:SyncState.NeedsReboot = $false
                $ans = [System.Windows.MessageBox]::Show(
                    "WSL2 Windows features were activated. Restart your PC now, then run ShellForge (main.ps1) again to finish Kali setup.`n`nRestart computer now?",
                    'Restart Required for WSL2',
                    [System.Windows.MessageBoxButton]::YesNo,
                    [System.Windows.MessageBoxImage]::Question
                )
                if ($ans -eq [System.Windows.MessageBoxResult]::Yes) {
                    Restart-Computer -Force
                }
            }
        }
    })
    $timer.Start()

    $runAsync = {
        param([string]$Label, [scriptblock]$Action, [hashtable]$Opts = @{})
        if ($script:BgWorker) {
            [System.Windows.MessageBox]::Show('An operation is already running. Please wait.', 'Busy') | Out-Null
            return
        }
        $targetScript = Get-EffectiveScriptPath
        if (-not $targetScript) {
            [System.Windows.MessageBox]::Show('Unable to resolve script path for background runspace.', 'Error') | Out-Null
            return
        }
        $ctrl['TxtStatus'].Text = $Label
        $ctrl['ProgressBarMain'].IsIndeterminate = $true
        $ps = [powershell]::Create()
        $ps.AddScript({
            param($ScriptFile, $ActionCode, $Queue, $Sync, $Options)
            . $ScriptFile -Mode Check | Out-Null
            $script:LogSink = $Queue
            & ([scriptblock]::Create($ActionCode)) $Sync $Options
        }) | Out-Null
        $ps.AddArgument($targetScript) | Out-Null
        $ps.AddArgument($Action.ToString()) | Out-Null
        $ps.AddArgument($script:LogSink) | Out-Null
        $ps.AddArgument($script:SyncState) | Out-Null
        $ps.AddArgument($Opts) | Out-Null
        $handle = $ps.BeginInvoke()
        $script:BgWorker = @{ PS = $ps; Handle = $handle }
    }

    $ctrl['BtnRefreshPrereq'].Add_Click({ & $refreshPrereqs; Write-SuiteLog 'Prerequisite table refreshed.' 'INFO' })
    $ctrl['BtnInstallPrereq'].Add_Click({
        & $runAsync 'Installing missing prerequisites...' {
            param($Sync, $Opts)
            $r = Install-AllPrerequisites
            if ($r.NeedsReboot) { $Sync.NeedsReboot = $true; Write-SuiteLog 'RESTART REQUIRED before continuing WSL/Kali setup.' 'WARN' }
        }
    })
    $ctrl['BtnEnableWsl'].Add_Click({
        & $runAsync 'Checking/Activating WSL2...' {
            param($Sync, $Opts)
            $r = Enable-WslPrerequisite
            if ($r.NeedsReboot) { $Sync.NeedsReboot = $true } else { [void](Install-KaliDistro) }
        }
    })
    $ctrl['BtnInstallRecommended'].Add_Click({
        & $runAsync 'Running full recommended setup...' {
            param($Sync, $Opts)
            $r = Install-AllPrerequisites
            Install-EnginesAndFonts
            Install-PowerShellAndCmdConfigs
            Install-WindowsTerminalConfig
            if (-not $r.NeedsReboot) { Install-WslKaliProConfig } else { $Sync.NeedsReboot = $true }
            Install-IdeTerminals
            Install-T3AndGitSetup
            Invoke-VerificationSuite
        }
    })
    $ctrl['BtnInstallSelected'].Add_Click({
        $opts = @{
            Engines = [bool]$ctrl['ChkEngines'].IsChecked
            Fonts   = [bool]$ctrl['ChkFonts'].IsChecked
            Addons  = [bool]$ctrl['ChkAddons'].IsChecked
            Shell   = [bool]$ctrl['ChkShellConfigs'].IsChecked
            WinTerm = [bool]$ctrl['ChkWinTerm'].IsChecked
            Wsl     = [bool]$ctrl['ChkWslKali'].IsChecked
            Ides    = [bool]$ctrl['ChkIdes'].IsChecked
            T3Git   = [bool]$ctrl['ChkT3Git'].IsChecked
        }
        & $runAsync 'Running selected modules...' {
            param($Sync, $Opts)
            if ($Opts.Engines -or $Opts.Fonts -or $Opts.Addons) {
                Install-EnginesAndFonts -InstallEngines $Opts.Engines -InstallFonts $Opts.Fonts -InstallAddons $Opts.Addons
            }
            if ($Opts.Shell)   { Install-PowerShellAndCmdConfigs }
            if ($Opts.WinTerm) { Install-WindowsTerminalConfig }
            if ($Opts.Wsl)     { Install-WslKaliProConfig }
            if ($Opts.Ides)    { Install-IdeTerminals }
            if ($Opts.T3Git)   { Install-T3AndGitSetup }
            Invoke-VerificationSuite
        } $opts
    })
    $ctrl['BtnVerifyNow'].Add_Click({ & $runAsync 'Verifying all terminals...' { param($Sync, $Opts) Invoke-VerificationSuite } })
    $ctrl['BtnLaunch4Pane'].Add_Click({ Start-FourPaneDemo })
    $ctrl['BtnAuthGh'].Add_Click({ Start-Process 'cmd.exe' -ArgumentList '/k gh auth login' })
    $ctrl['BtnAuthClaude'].Add_Click({ Start-Process 'cmd.exe' -ArgumentList '/k claude auth login' })
    $ctrl['BtnAuthCodex'].Add_Click({ Start-Process 'cmd.exe' -ArgumentList '/k codex login' })
    $ctrl['BtnRestartPc'].Add_Click({
        $ans = [System.Windows.MessageBox]::Show('Restart Windows now?', 'Confirm Restart', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)
        if ($ans -eq [System.Windows.MessageBoxResult]::Yes) { Restart-Computer -Force }
    })
    $ctrl['BtnExitTop'].Add_Click({ $win.Close() })
    $ctrl['BtnExitFinish'].Add_Click({ $win.Close() })

    if (Test-Path $script:ResumeFlag) {
        Write-SuiteLog 'Detected post-reboot resume flag! Checking WSL status and ready to continue.' 'OK'
        Remove-Item $script:ResumeFlag -Force -ErrorAction SilentlyContinue
    } else {
        Write-SuiteLog 'Ready. Click "Re-Scan Prerequisites" or choose sections from the left menu.' 'INFO'
    }

    [void]$win.ShowDialog()
    $timer.Stop()
}

# ==============================================================================
# 6. INTERACTIVE TUI FALLBACK (ANSI TERMINAL MENU)
# ==============================================================================

function Start-TuiMenu {
    if ([Console]::IsInputRedirected) {
        Write-SuiteLog 'Interactive TUI requires an attached console input. Printing prerequisite audit instead.' 'WARN'
        Get-PrereqReport | Format-Table Name, Category, Installed, Detail -AutoSize
        return
    }
    while ($true) {
        try { Clear-Host } catch {}
        $ws = Get-WslState
        Write-Host '======================================================================' -ForegroundColor Cyan
        Write-Host '  PRO TERMINAL & DEV SUITE INSTALLER  [TUI Mode]' -ForegroundColor White
        Write-Host "  PS: $($PSVersionTable.PSVersion) | Admin: $(Test-IsAdmin) | WSL Kali: $($ws.HasKali) | Reboot: $(Test-PendingReboot)" -ForegroundColor DarkGray
        Write-Host '======================================================================' -ForegroundColor Cyan
        Write-Host '  [1] Prerequisite Check (PS7 MSI, Winget, Git, GH, WT, WSL2, Tools)' -ForegroundColor Yellow
        Write-Host '  [2] Install Missing Prerequisites (PS7 x64 MSI + Core + WSL2 Enable)'
        Write-Host '  [3] Install Engines, Clink AutoSuggest, Terminal-Icons & Nerd Font'
        Write-Host '  [4] Apply PowerShell (OMP), CMD (Starship) & Windows Terminal Themes'
        Write-Host '  [5] Configure WSL Kali (Zsh + Starship) & Dev IDEs (VS Code / VS 18)'
        Write-Host '  [6] Configure T3 Code Global Setup & Git Safe/Branch Defaults'
        Write-Host '  [7] Run Full Recommended Setup (Steps 2 -> 6)' -ForegroundColor Green
        Write-Host '  [8] Run Verification Suite & Launch 4-Pane Demo' -ForegroundColor Magenta
        Write-Host '  [9] Launch Interactive Logins (gh / claude / codex)'
        Write-Host '  [0] Exit' -ForegroundColor Red
        Write-Host '======================================================================' -ForegroundColor Cyan
        $choice = Read-Host 'Select option [0-9]'
        switch ($choice) {
            '1' {
                Get-PrereqReport | Format-Table Name, Category, Installed, Detail -AutoSize
                Read-Host 'Press Enter to return'
            }
            '2' {
                $r = Install-AllPrerequisites
                if ($r.NeedsReboot) {
                    $ans = Read-Host 'WSL requires a Windows restart. Restart now? (y/N)'
                    if ($ans -eq 'y' -or $ans -eq 'Y') { Restart-Computer -Force }
                }
                Read-Host 'Press Enter to continue'
            }
            '3' { Install-EnginesAndFonts; Read-Host 'Press Enter to continue' }
            '4' { Install-PowerShellAndCmdConfigs; Install-WindowsTerminalConfig; Read-Host 'Press Enter to continue' }
            '5' { Install-WslKaliProConfig; Install-IdeTerminals; Read-Host 'Press Enter to continue' }
            '6' { Install-T3AndGitSetup; Read-Host 'Press Enter to continue' }
            '7' {
                $r = Install-AllPrerequisites
                Install-EnginesAndFonts
                Install-PowerShellAndCmdConfigs
                Install-WindowsTerminalConfig
                if (-not $r.NeedsReboot) { Install-WslKaliProConfig }
                Install-IdeTerminals
                Install-T3AndGitSetup
                Invoke-VerificationSuite
                Read-Host 'Setup finished. Press Enter to continue'
            }
            '8' { Invoke-VerificationSuite; Start-FourPaneDemo; Read-Host 'Press Enter to continue' }
            '9' {
                Write-Host '1) gh auth login  2) claude auth login  3) codex login'
                $a = Read-Host 'Choose [1-3]'
                if ($a -eq '1') { & (Get-RealGhExe) auth login }
                elseif ($a -eq '2') { & claude auth login }
                elseif ($a -eq '3') { & codex login }
                Read-Host 'Press Enter to continue'
            }
            '0' { return }
        }
    }
}

# ==============================================================================
# 7. ENTRY POINT
# ==============================================================================

# Dot-source guard: when invoked from background runspace with -Mode Check, load functions only
if ($MyInvocation.InvocationName -eq '.') {
    return
}

switch ($Mode) {
    'Check' {
        Get-PrereqReport | Format-Table Name, Category, Installed, Detail -AutoSize
    }
    'Tui' {
        Start-TuiMenu
    }
    'Gui' {
        Start-WpfGui
    }
    default {
        $canGui = [Environment]::UserInteractive -and (-not [Console]::IsInputRedirected)
        if ($canGui) {
            try { Start-WpfGui }
            catch {
                Write-SuiteLog "WPF unavailable ($($_.Exception.Message)); switching to TUI mode." 'WARN'
                Start-TuiMenu
            }
        } else {
            Start-TuiMenu
        }
    }
}
