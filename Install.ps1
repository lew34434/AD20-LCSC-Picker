[CmdletBinding()]
param(
    [switch]$Rollback,
    [string]$InstallRoot = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'AD-LCSC-Picker'),
    [string]$AdLibraryRoot = (Join-Path ([Environment]::GetFolderPath('CommonDocuments')) 'Altium\AD20\Library'),
    [string]$ProfileDir
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($true)
$ascii = [Text.Encoding]::ASCII
$installRoot = [IO.Path]::GetFullPath($InstallRoot)
$pluginDir = Join-Path $installRoot 'plugin'
$rollbackRoot = Join-Path $installRoot 'rollback'
$libraryDir = Join-Path ([IO.Path]::GetFullPath($AdLibraryRoot)) 'self_add\LCSC'

function Get-ByteHash([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Write-Atomic([string]$Path, [byte[]]$Bytes) {
    $parent = Split-Path -Parent $Path
    [IO.Directory]::CreateDirectory($parent) | Out-Null
    $temp = Join-Path $parent ('.lcsc-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temp, $Bytes)
        if ([IO.File]::Exists($Path)) {
            $temporaryBackup = $temp + '.old'
            [IO.File]::Replace($temp, $Path, $temporaryBackup)
            [IO.File]::Delete($temporaryBackup)
        } else {
            [IO.File]::Move($temp, $Path)
        }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Get-MenuUpdate([string]$Path, [string]$Project) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $encoding = [Text.Encoding]::Default
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
        $encoding = $utf8
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) {
        $encoding = [Text.Encoding]::Unicode
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) {
        $encoding = [Text.Encoding]::BigEndianUnicode
    }
    # Decode the BOM as part of the string so its original bytes are preserved.
    $original = $encoding.GetString($bytes)
    if ((Get-ByteHash ($encoding.GetBytes($original))) -ne (Get-ByteHash $bytes) -or
        $original -notmatch '(?m)^Tree SchCustom[ \t]') {
        throw 'This DXP.RCS format could not be verified.'
    }
    if ($Project.Contains("'") -or $encoding.GetString($encoding.GetBytes($Project)) -cne $Project) {
        throw 'The script project path cannot be written safely to DXP.RCS.'
    }
    $caption = -join (31435,21019,36873,22120,20214 | ForEach-Object { [char]$_ })
    if ($encoding.GetString($encoding.GetBytes($caption)) -cne $caption) { $caption = 'LCSC Part Picker' }
    $existing = [regex]'(?m)^(PL\s+\S+\s+Command=''ScriptingSystem:RunScript''\s+Params=''ProjectName=)[^''|]+(\|ProcName=PickerDialog\.pas>OpenLcscPicker'')'
    if ($existing.IsMatch($original)) {
        $updated = $existing.Replace($original, {
            param($match)
            $match.Groups[1].Value + $Project + $match.Groups[2].Value
        })
    } else {
        $nl = [Environment]::NewLine
        $suffix = [guid]::NewGuid().ToString('N').Substring(0, 10)
        $command = 'LcscPicker_' + $suffix
        $insertion = 'LcscPickerInsert_' + $suffix
        $menu = @(
            "PL $command Command='ScriptingSystem:RunScript' Params='ProjectName=$Project|ProcName=PickerDialog.pas>OpenLcscPicker' Caption='$caption' DefaultChecked=0  End",
            "Insertion $insertion TargetID='MNSchematicMenu' InsertType='After' RefID0='MNSchematic_Help10' ",
            "    Link _User PLID='$command'      End",
            'End'
        ) -join $nl
        $updated = $original.TrimEnd([char]13, [char]10) + $nl + $menu + $nl
    }
    return ,($encoding.GetBytes($updated))
}

function Restore-Files($Entries, [string]$BackupDir) {
    foreach ($entry in $Entries) {
        if ($entry.Backup) {
            $original = [IO.File]::ReadAllBytes((Join-Path $BackupDir $entry.Backup))
            Write-Atomic $entry.Path $original
        } elseif ([IO.File]::Exists($entry.Path)) {
            [IO.File]::Delete($entry.Path)
        }
    }
}

if (Get-Process -Name X2,DXP -ErrorAction SilentlyContinue) {
    throw 'Save your work and close Altium Designer before installing or rolling back. Setup does not close it.'
}

[IO.Directory]::CreateDirectory($rollbackRoot) | Out-Null
$setupLock = [IO.File]::Open((Join-Path $rollbackRoot 'setup.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    if ($Rollback) {
        $receipt = Get-ChildItem -LiteralPath $rollbackRoot -Directory |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'installed.json' } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (-not $receipt) { throw 'No completed installation was found to roll back.' }
        $entries = Get-Content -LiteralPath $receipt -Encoding UTF8 -Raw | ConvertFrom-Json
        foreach ($entry in $entries) {
            if (-not [IO.File]::Exists($entry.Path) -or
                (Get-ByteHash ([IO.File]::ReadAllBytes($entry.Path))) -ne $entry.InstalledHash) {
                throw "A file changed after installation. Keep the current file and use the backup at $(Split-Path $receipt): $($entry.Path)"
            }
        }
        Restore-Files $entries (Split-Path $receipt)
        Move-Item -LiteralPath $receipt -Destination (Join-Path (Split-Path $receipt) 'rolled-back.json')
        Write-Host 'Rollback complete.'
        return
    }

    if (-not (Test-Path -LiteralPath $AdLibraryRoot -PathType Container)) {
        throw "AD20 Library directory not found: $AdLibraryRoot. Supply -AdLibraryRoot if AD20 uses a different folder."
    }
    $payload = Join-Path $PSScriptRoot 'payload'
    $plan = New-Object 'System.Collections.Generic.List[object]'
    $scriptProject = Join-Path $pluginDir 'LcscPicker.PrjScr'
    $pluginFiles = @(
        'LcscPicker.PrjScr', 'PickerDialog.pas', 'PickerDialog.dfm', 'LcscCatalog.exe',
        'LcscCatalog.cs', 'SelectedLibrary.cs',
        'tools\npnp\v3.1.0\npnp.exe', 'tools\npnp\v3.1.0\LICENSE',
        'tools\npnp\v3.1.0\README.md'
    )
    foreach ($relative in $pluginFiles) {
        $bytes = [IO.File]::ReadAllBytes((Join-Path $payload "plugin\$relative"))
        if ($relative -eq 'PickerDialog.pas') {
            $script = $ascii.GetString($bytes)
            $marker = '{LCSC_INSTALL_DIRECTORY}'
            if (-not $script.Contains($marker)) { throw 'The script install location template is missing.' }
            $directory = $pluginDir.TrimEnd('\') + '\'
            $pascal = [regex]::Replace($directory, "[^ -~]|'", {
                param($match)
                "' + Chr(" + [int][char]$match.Value + ") + '"
            })
            $bytes = $ascii.GetBytes($script.Replace($marker, $pascal))
        }
        $plan.Add([pscustomobject]@{ Path = (Join-Path $pluginDir $relative); Bytes = $bytes })
    }
    $plan.Add([pscustomobject]@{
        Path = (Join-Path $pluginDir 'selected-library.path')
        Bytes = [byte[]]($utf8.GetPreamble() + $utf8.GetBytes($libraryDir + [Environment]::NewLine))
    })

    $hasPcbLib = [IO.File]::Exists((Join-Path $libraryDir 'SelectedParts.PcbLib'))
    $hasSchLib = [IO.File]::Exists((Join-Path $libraryDir 'SelectedParts.SchLib'))
    if ($hasPcbLib -ne $hasSchLib) { throw "The existing LCSC library pair is incomplete: $libraryDir" }
    if ($hasPcbLib) {
        Write-Host 'Existing SelectedParts libraries and indexes will be retained.'
    } else {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $payload 'library') -File) {
            $target = Join-Path $libraryDir $file.Name
            if ([IO.File]::Exists($target)) { throw "An existing library index would be overwritten: $target" }
            $plan.Add([pscustomobject]@{ Path = $target; Bytes = [IO.File]::ReadAllBytes($file.FullName) })
        }
    }

    if (-not $ProfileDir) {
        $profiles = @(Get-ChildItem -LiteralPath (Join-Path $env:APPDATA 'Altium') -Directory -Filter 'Altium Designer {*}' -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'DXP.RCS') -PathType Leaf })
        if ($profiles.Count -eq 1) { $ProfileDir = $profiles[0].FullName }
    }
    $menuInstalled = $false
    if ($ProfileDir) {
        $rcs = Join-Path ([IO.Path]::GetFullPath($ProfileDir)) 'DXP.RCS'
        try {
            $plan.Add([pscustomobject]@{ Path = $rcs; Bytes = (Get-MenuUpdate $rcs $scriptProject) })
            $menuInstalled = $true
        } catch {
            Write-Warning "$($_.Exception.Message) Use File > Run Script to open the picker."
        }
    } else {
        Write-Warning 'No unique Altium profile was found. Use File > Run Script or rerun setup with -ProfileDir.'
    }

    $backupDir = Join-Path $rollbackRoot ((Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $written = New-Object 'System.Collections.Generic.List[object]'
    try {
        foreach ($item in $plan) {
            $hash = Get-ByteHash $item.Bytes
            $snapshot = ''
            if ([IO.File]::Exists($item.Path)) {
                if ((Get-ByteHash ([IO.File]::ReadAllBytes($item.Path))) -eq $hash) { continue }
                [IO.Directory]::CreateDirectory($backupDir) | Out-Null
                $snapshot = 'original-' + $written.Count
                [IO.File]::Copy($item.Path, (Join-Path $backupDir $snapshot))
            }
            $entry = [pscustomobject]@{ Path = $item.Path; Backup = $snapshot; InstalledHash = $hash }
            Write-Atomic $item.Path $item.Bytes
            $written.Add($entry)
        }
        if ($written.Count -gt 0) {
            $receipt = ConvertTo-Json -InputObject @($written.ToArray()) -Depth 3
            Write-Atomic (Join-Path $backupDir 'installed.json') ($utf8.GetBytes($receipt))
            Write-Host "Rollback backup: $backupDir"
        }
    } catch {
        Restore-Files $written.ToArray() $backupDir
        throw
    }
    Write-Host "Script project: $scriptProject"
    Write-Host "Library: $libraryDir"
    if ($menuInstalled) { Write-Host 'Schematic menu entry configured.' }
    Write-Host 'Installation complete.'
} finally {
    $setupLock.Dispose()
}
