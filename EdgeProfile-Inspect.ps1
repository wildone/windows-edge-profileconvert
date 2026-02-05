<# 
.SYNOPSIS
  Inspect a Microsoft Edge profile's Preferences JSON for Work/Personal signals,
  show planned "Personal -> Work-like" actions. Use -Convert or -Rollback to act.

.DESCRIPTION
  - Always shows the planned actions. No -Convert and no -Rollback = inspect only (no writes).
  - -Convert: copy original to backup as Preferences.<timestamp>.bak; write converted JSON to backup as Preferences.<timestamp>.converted; validate (not 0 bytes, valid JSON); copy .converted back to profile.
  - -Rollback: restore Preferences from the latest backup (or -RollbackBackupPath).

  IMPORTANT: UNSUPPORTED hack. Edits Edge profile state.

.PARAMETER ProfileName
  Target profile: display name or folder name (e.g. "Personal" or "Profile 5"). Position 0.

.PARAMETER WorkTemplateProfileName
  Work profile to copy values from (required for -Convert). Display or folder name. Position 1.

.PARAMETER UserDataDir
  Edge User Data directory. Default: %LOCALAPPDATA%\Microsoft\Edge\User Data

.PARAMETER BackupRoot
  Root for backups. Default: current directory. Backups go to <BackupRoot>\backup\<profile name>\.

.PARAMETER Convert
  Copy original to backup\Preferences.<timestamp>.bak; convert and write to backup\Preferences.<timestamp>.converted; validate; copy .converted back to profile.

.PARAMETER Rollback
  Restore Preferences from the latest backup in the profile's backup folder (or -RollbackBackupPath). Mutually exclusive with -Convert.

.PARAMETER RollbackBackupPath
  Explicit backup file to restore from (Preferences.*.bak). If not set, -Rollback uses the most recent backup.

.PARAMETER AsJson
  Output as JSON instead of formatted text.

.EXAMPLE
  # Inspect + show planned actions (no writes)
  .\EdgeProfile-Inspect.v3.ps1 "Personal" "Work"

.EXAMPLE
  # Convert (backup and apply)
  .\EdgeProfile-Inspect.v3.ps1 "Personal" "Profile 8" -Convert

.EXAMPLE
  # Rollback to latest backup
  .\EdgeProfile-Inspect.v3.ps1 "Personal" -Rollback

.EXAMPLE
  # Rollback from a specific backup file
  .\EdgeProfile-Inspect.v3.ps1 "Personal" -Rollback -RollbackBackupPath ".\backup\Personal\Preferences.20260205-162705.bak"
#>

[CmdletBinding(SupportsShouldProcess=$true)]
param(
  [Parameter(Mandatory=$true, Position=0)]
  [string]$ProfileName,

  [Parameter(Mandatory=$false, Position=1)]
  [string]$WorkTemplateProfileName,

  [Parameter(Mandatory=$false)]
  [string]$UserDataDir = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'),

  [Parameter(Mandatory=$false)]
  [string]$BackupRoot = (Get-Location).Path,

  [switch]$Convert,

  [switch]$Rollback,

  [string]$RollbackBackupPath,

  [switch]$AsJson
)

Set-StrictMode -Version Latest

function Read-JsonFile {
  param(
    [Parameter(Mandatory=$true)][string]$Path,
    [int]$Depth = 100
  )
  if (-not (Test-Path -LiteralPath $Path)) { throw "JSON file not found: $Path" }
  $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
  $trimmed = $raw.Trim()
  if ([string]::IsNullOrEmpty($trimmed)) {
    throw "JSON file is empty: $Path"
  }
  $isPwsh7 = $PSVersionTable.PSVersion.Major -ge 7
  $obj = if ($isPwsh7) { $raw | ConvertFrom-Json -Depth $Depth } else { $raw | ConvertFrom-Json }
  if ($null -eq $obj) {
    throw "JSON file parsed as null (invalid or just 'null'): $Path"
  }
  return $obj
}

function Write-JsonFile {
  param(
    [Parameter(Mandatory=$true)]$Obj,
    [Parameter(Mandatory=$true)][string]$Path,
    [int]$Depth = 100
  )
  $json = $Obj | ConvertTo-Json -Depth $Depth
  Set-Content -LiteralPath $Path -Value $json -Encoding UTF8 -NoNewline
}

function Get-BackupProfileDir {
  param(
    [Parameter(Mandatory=$true)][string]$BackupRoot,
    [Parameter(Mandatory=$true)][string]$ProfileName
  )
  $sanitized = $ProfileName -replace '[\\/:*?"<>|]', '_'
  return Join-Path (Join-Path $BackupRoot "backup") $sanitized
}

function Copy-PreferencesToBackupFolder {
  param(
    [Parameter(Mandatory=$true)][string]$PreferencesPath,
    [Parameter(Mandatory=$true)][string]$BackupDir,
    [Parameter(Mandatory=$true)][string]$Timestamp,
    [Parameter(Mandatory=$true)][string]$Suffix
  )
  $leaf = Split-Path -Leaf $PreferencesPath
  $dest = Join-Path $BackupDir "$leaf.$Timestamp.$Suffix"
  Copy-Item -LiteralPath $PreferencesPath -Destination $dest -Force
  return $dest
}

function Test-ValidJsonFile {
  param([Parameter(Mandatory=$true)][string]$Path)
  $item = Get-Item -LiteralPath $Path -ErrorAction Stop
  if ($item.Length -eq 0) { return $false }
  try {
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    $null = $raw | ConvertFrom-Json -ErrorAction Stop
    return $true
  } catch {
    return $false
  }
}

function Get-LatestPreferencesBackup {
  param([Parameter(Mandatory=$true)][string]$BackupDir)

  $pattern = "Preferences.*.bak"
  $candidates = Get-ChildItem -LiteralPath $BackupDir -File -Filter $pattern -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending

  if (-not $candidates -or $candidates.Count -eq 0) {
    throw "No backup files found matching '$pattern' in: $BackupDir"
  }
  return $candidates[0].FullName
}

function Restore-PreferencesBackup {
  param(
    [Parameter(Mandatory=$true)][string]$PreferencesPath,
    [Parameter(Mandatory=$true)][string]$BackupPath
  )
  if (-not (Test-Path -LiteralPath $BackupPath)) { throw "Backup file not found: $BackupPath" }

  $prefName = Split-Path -Leaf $PreferencesPath
  $bakName  = Split-Path -Leaf $BackupPath
  if ($bakName -notlike "$prefName.*.bak") {
    throw "Backup file does not look like a Preferences backup: $bakName"
  }

  Copy-Item -LiteralPath $BackupPath -Destination $PreferencesPath -Force
}

function Get-EdgeProfileFolderByName {
  param(
    [Parameter(Mandatory=$true)][string]$ProfileName,
    [Parameter(Mandatory=$true)][string]$UserDataDir
  )

  $localStatePath = Join-Path $UserDataDir 'Local State'
  $ls = Read-JsonFile -Path $localStatePath -Depth 100

  # Match by folder name (e.g. "Profile 5") or display name (e.g. "Personal")
  $cache = $ls.profile.info_cache
  if (-not $cache) { throw "Could not find profile.info_cache in Local State ($localStatePath)." }

  $profileMatches = @()
  foreach ($prop in $cache.PSObject.Properties) {
    $folder = $prop.Name
    $info   = $prop.Value
    $nameMatches = $null -ne $info -and $info.name -eq $ProfileName
    $folderMatches = $folder -eq $ProfileName
    if ($nameMatches -or $folderMatches) {
      $profileMatches += [pscustomobject]@{
        Folder = $folder
        Name   = if ($null -ne $info) { $info.name } else { $folder }
        User   = if ($null -ne $info) { $info.user_name } else { $null }
        GaiaId = if ($null -ne $info) { $info.gaia_id } else { $null }
      }
    }
  }

  if ($profileMatches.Count -eq 0) {
    $available = ($cache.PSObject.Properties | ForEach-Object {
      $f = $_.Name
      $n = $_.Value.name
      if ($n -and $n -ne $f) { "$f ($n)" } else { $f }
    } | Sort-Object -Unique) -join ", "
    throw "Profile '$ProfileName' not found. Available: $available"
  }

  if ($profileMatches.Count -gt 1) { Write-Warning "Multiple profiles match '$ProfileName'. Using the first match." }
  return $profileMatches[0]
}

function Ensure-Object {
  param([Parameter(Mandatory=$true)]$Root, [Parameter(Mandatory=$true)][string]$Path)
  $cur = $Root
  foreach ($k in $Path.Split('.')) {
    $p = $cur.PSObject.Properties[$k]
    if ($null -eq $p -or $null -eq $p.Value) {
      $newObj = [pscustomobject]@{}
      $cur | Add-Member -NotePropertyName $k -NotePropertyValue $newObj -Force
      $cur = $newObj
    } else {
      $cur = $p.Value
    }
  }
  return $cur
}

function Set-PathValue {
  param([Parameter(Mandatory=$true)]$Root, [Parameter(Mandatory=$true)][string]$Path, [Parameter(Mandatory=$true)]$Value)
  $parts = $Path.Split('.')
  if ($parts.Count -eq 1) {
    $Root | Add-Member -NotePropertyName $parts[0] -NotePropertyValue $Value -Force
    return
  }
  $parentPath = ($parts[0..($parts.Count-2)] -join '.')
  $leaf = $parts[-1]
  $parent = Ensure-Object -Root $Root -Path $parentPath
  $parent | Add-Member -NotePropertyName $leaf -NotePropertyValue $Value -Force
}

function Get-PathValue {
  param([Parameter(Mandatory=$true)]$Root, [Parameter(Mandatory=$true)][string]$Path)
  $cur = $Root
  foreach ($seg in $Path.Split('.')) {
    if ($null -eq $cur) { return $null }
    $p = $cur.PSObject.Properties[$seg]
    if ($null -eq $p) { return $null }
    $cur = $p.Value
  }
  return $cur
}

function Remove-Path {
  param([Parameter(Mandatory=$true)]$Root, [Parameter(Mandatory=$true)][string]$Path)
  $parts = $Path.Split('.')
  if ($parts.Count -eq 1) {
    $Root.PSObject.Properties.Remove($parts[0]) | Out-Null
    return
  }
  $parentPath = ($parts[0..($parts.Count-2)] -join '.')
  $leaf = $parts[-1]
  $parent = Get-PathValue -Root $Root -Path $parentPath
  if ($null -ne $parent) { $parent.PSObject.Properties.Remove($leaf) | Out-Null }
}

function Copy-Path {
  param([Parameter(Mandatory=$true)]$From, [Parameter(Mandatory=$true)]$To, [Parameter(Mandatory=$true)][string]$Path)
  $val = Get-PathValue -Root $From -Path $Path
  if ($null -ne $val) { Set-PathValue -Root $To -Path $Path -Value $val }
}

function Preview-Value {
  param($Value)
  if ($null -eq $Value) { return $null }
  if ($Value -is [string] -or $Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double]) { return $Value }
  try { return ($Value | ConvertTo-Json -Depth 10 -Compress) } catch { return "$Value" }
}

function Get-PlannedActions {
  param(
    [Parameter(Mandatory=$true)]$TargetPrefs,
    [Parameter(Mandatory=$false)]$TemplatePrefs
  )

  $actions = New-Object System.Collections.Generic.List[object]

  function Add-Action([string]$Kind, [string]$Path, [string]$Source, $DesiredValue) {
    $current = Get-PathValue -Root $TargetPrefs -Path $Path
    $needed = $false

    if ($Kind -eq 'Remove') {
      $needed = ($null -ne $current)
    } elseif ($Kind -eq 'Set') {
      if ($null -eq $current) { $needed = $true }
      else {
        $c = Preview-Value $current
        $d = Preview-Value $DesiredValue
        $needed = ($c -ne $d)
      }
    } elseif ($Kind -eq 'Copy') {
      if ($null -eq $TemplatePrefs) { $needed = $true }
      else {
        $tpl = Get-PathValue -Root $TemplatePrefs -Path $Path
        if ($null -eq $tpl) { $needed = $false }
        else {
          $c = Preview-Value $current
          $d = Preview-Value $tpl
          $needed = ($c -ne $d)
        }
      }
    }

    $actions.Add([pscustomobject]@{
      Action  = $Kind
      Path    = $Path
      Source  = $Source
      Desired = if ($Kind -eq 'Copy' -and $TemplatePrefs) { Preview-Value (Get-PathValue -Root $TemplatePrefs -Path $Path) } else { Preview-Value $DesiredValue }
      Current = Preview-Value $current
      Needed  = $needed
      Note    = if ($Kind -eq 'Copy' -and -not $TemplatePrefs) { 'Template required to copy value' } else { $null }
    }) | Out-Null
  }

  # Copy from template (root)
  Add-Action Copy 'account_info'             'template' $null
  Add-Action Copy 'edge_cloud_messaging'     'template' $null
  Add-Action Copy 'enterprise_profile_guid'  'template' $null
  Add-Action Copy 'kodiak'                   'template' $null
  Add-Action Copy 'muid'                     'template' $null

  # Remove (root)
  Add-Action Remove 'credentials_enable_autofill_passwords' 'remove' $null
  Add-Action Remove 'credentials_enable_autosignin'         'remove' $null
  Add-Action Remove 'credentials_enable_passwordreveal'     'remove' $null

  # dual_engine
  Add-Action Remove 'dual_engine.consumer_mode' 'remove' $null

  # edge
  Add-Action Set  'edge.account_type'                        'constant' 2
  Add-Action Set  'edge.profile_matches_os_primary_account'  'constant' $false
  Add-Action Copy 'edge.services'                            'template' $null

  # root
  Add-Action Set  'ntp.num_personal_suggestions'             'constant' 1
  Add-Action Set  'should_read_incoming_syncing_theme_prefs' 'constant' $false

  # profile
  Add-Action Set  'profile.using_gaia_avatar'                'constant' $true

  # sync
  Add-Action Set  'sync.edge_account_type'                   'constant' 2
  Add-Action Set  'sync.edge_feature_usage'                  'constant' $true
  Add-Action Set  'sync.cached_passphrase_type'              'constant' 2
  Add-Action Set  'sync.cached_persistent_auth_error'        'constant' $false
  Add-Action Set  'sync.cached_trusted_vault_auto_upgrade_experiment_group' 'constant' ''
  Add-Action Set  'sync.has_been_enabled'                    'constant' $true
  Add-Action Set  'sync.has_setup_completed'                 'constant' $true
  Add-Action Set  'sync.keep_everything_synced'              'constant' $true
  Add-Action Set  'sync.tabs'                                'constant' $true

  Add-Action Copy 'sync.gaia_id'                             'template' $null
  Add-Action Copy 'sync.keystore_encryption_key_state'       'template' $null
  Add-Action Copy 'sync.local_device_guids_with_timestamp'   'template' $null
  Add-Action Copy 'sync.transport_data_per_account'          'template' $null
  Add-Action Copy 'sync.sync_profile_info'                   'template' $null

  Add-Action Set  'sync_consent_recorded'                    'constant' $true

  Add-Action Remove 'sync.edge_workspaces'                   'remove' $null
  Add-Action Remove 'sync.edge_workspaces_edge_supported'    'remove' $null
  Add-Action Remove 'sync.passwords_per_account_pref_migration_done' 'remove' $null

  return $actions
}

function Apply-Convert {
  param(
    [Parameter(Mandatory=$true)]$TargetPrefs,
    [Parameter(Mandatory=$true)]$TemplatePrefs
  )

  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'account_info'
  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'edge_cloud_messaging'
  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'enterprise_profile_guid'
  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'kodiak'
  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'muid'

  Remove-Path -Root $TargetPrefs -Path 'credentials_enable_autofill_passwords'
  Remove-Path -Root $TargetPrefs -Path 'credentials_enable_autosignin'
  Remove-Path -Root $TargetPrefs -Path 'credentials_enable_passwordreveal'
  Remove-Path -Root $TargetPrefs -Path 'dual_engine.consumer_mode'

  Set-PathValue -Root $TargetPrefs -Path 'edge.account_type' -Value 2
  Set-PathValue -Root $TargetPrefs -Path 'edge.profile_matches_os_primary_account' -Value $false
  Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path 'edge.services'

  Set-PathValue -Root $TargetPrefs -Path 'ntp.num_personal_suggestions' -Value 1
  Set-PathValue -Root $TargetPrefs -Path 'should_read_incoming_syncing_theme_prefs' -Value $false
  Set-PathValue -Root $TargetPrefs -Path 'profile.using_gaia_avatar' -Value $true

  Set-PathValue -Root $TargetPrefs -Path 'sync.edge_account_type' -Value 2
  Set-PathValue -Root $TargetPrefs -Path 'sync.edge_feature_usage' -Value $true
  Set-PathValue -Root $TargetPrefs -Path 'sync.cached_passphrase_type' -Value 2
  Set-PathValue -Root $TargetPrefs -Path 'sync.cached_persistent_auth_error' -Value $false
  Set-PathValue -Root $TargetPrefs -Path 'sync.cached_trusted_vault_auto_upgrade_experiment_group' -Value ''
  Set-PathValue -Root $TargetPrefs -Path 'sync.has_been_enabled' -Value $true
  Set-PathValue -Root $TargetPrefs -Path 'sync.has_setup_completed' -Value $true
  Set-PathValue -Root $TargetPrefs -Path 'sync.keep_everything_synced' -Value $true
  Set-PathValue -Root $TargetPrefs -Path 'sync.tabs' -Value $true

  foreach ($p in @(
    'sync.gaia_id',
    'sync.keystore_encryption_key_state',
    'sync.local_device_guids_with_timestamp',
    'sync.transport_data_per_account',
    'sync.sync_profile_info'
  )) { Copy-Path -From $TemplatePrefs -To $TargetPrefs -Path $p }

  Set-PathValue -Root $TargetPrefs -Path 'sync_consent_recorded' -Value $true

  Remove-Path -Root $TargetPrefs -Path 'sync.edge_workspaces'
  Remove-Path -Root $TargetPrefs -Path 'sync.edge_workspaces_edge_supported'
  Remove-Path -Root $TargetPrefs -Path 'sync.passwords_per_account_pref_migration_done'

  return $TargetPrefs
}

# --- main ---
if (-not (Test-Path -LiteralPath $UserDataDir)) { throw "Edge User Data directory not found: $UserDataDir" }
if ($Convert -and $Rollback) { throw "Use either -Convert or -Rollback, not both." }

$targetMatch = Get-EdgeProfileFolderByName -ProfileName $ProfileName -UserDataDir $UserDataDir
$targetPrefsPath = Join-Path (Join-Path $UserDataDir $targetMatch.Folder) 'Preferences'

$templatePrefs = $null
$templateMatch = $null
if ($WorkTemplateProfileName) {
  $templateMatch = Get-EdgeProfileFolderByName -ProfileName $WorkTemplateProfileName -UserDataDir $UserDataDir
  $templatePrefsPath = Join-Path (Join-Path $UserDataDir $templateMatch.Folder) 'Preferences'
  $templatePrefs = Read-JsonFile -Path $templatePrefsPath -Depth 100
}

$targetPrefs = Read-JsonFile -Path $targetPrefsPath -Depth 100
if ($null -eq $targetPrefs) {
  throw "Preferences file is empty or invalid JSON: $targetPrefsPath"
}
$planned = Get-PlannedActions -TargetPrefs $targetPrefs -TemplatePrefs $templatePrefs

$backupProfileDir = Get-BackupProfileDir -BackupRoot $BackupRoot -ProfileName $targetMatch.Name

$result = [pscustomobject]@{
  Mode            = 'Inspect'
  BackupDir       = $backupProfileDir
  TargetProfile   = [pscustomobject]@{
    ProfileName   = $targetMatch.Name
    ProfileFolder = $targetMatch.Folder
    UserName      = $targetMatch.User
    GaiaId        = $targetMatch.GaiaId
    UserDataDir   = $UserDataDir
    Name          = Get-PathValue -Root $targetPrefs -Path 'profile.name'
  }
  TemplateProfile = if ($templateMatch) {
    [pscustomobject]@{
      ProfileName   = $templateMatch.Name
      ProfileFolder = $templateMatch.Folder
      UserName      = $templateMatch.User
      GaiaId        = $templateMatch.GaiaId
      Name          = if ($templatePrefs) { Get-PathValue -Root $templatePrefs -Path 'profile.name' } else { $null }
    }
  } else { $null }
  PreferencesPath = $targetPrefsPath
  PlannedActions  = $planned
  BackupPath      = $null
  ConvertedPath   = $null
  RollbackBackupPath = $null
}

if ($Convert) {
  if (-not $WorkTemplateProfileName) { throw "-WorkTemplateProfileName is required when using -Convert." }
  if (-not $templatePrefs) { throw "Template profile Preferences could not be loaded." }

  if ($PSCmdlet.ShouldProcess($targetPrefsPath, "Backup Preferences and apply Work-like changes")) {
    if (-not (Test-Path -LiteralPath $backupProfileDir)) {
      New-Item -ItemType Directory -Path $backupProfileDir -Force | Out-Null
    }
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
    $bakPath = Copy-PreferencesToBackupFolder -PreferencesPath $targetPrefsPath -BackupDir $backupProfileDir -Timestamp $ts -Suffix "bak"
    $convertedPath = Join-Path $backupProfileDir "Preferences.$ts.converted"
    $updatedPrefs = Apply-Convert -TargetPrefs $targetPrefs -TemplatePrefs $templatePrefs
    Write-JsonFile -Obj $updatedPrefs -Path $convertedPath -Depth 100
    if (-not (Test-ValidJsonFile -Path $convertedPath)) {
      throw "Converted file failed validation: $convertedPath is 0 bytes or not valid JSON. Original unchanged at $targetPrefsPath. Backup at $bakPath."
    }
    Copy-Item -LiteralPath $convertedPath -Destination $targetPrefsPath -Force
    $result.BackupPath = $bakPath
    $result.ConvertedPath = $convertedPath
    $result.Mode = 'Backup and convert'
  }
}

if ($Rollback) {
  $backupToUse = if ($RollbackBackupPath) { $RollbackBackupPath } else { Get-LatestPreferencesBackup -BackupDir $backupProfileDir }
  $result.RollbackBackupPath = $backupToUse

  if ($PSCmdlet.ShouldProcess($targetPrefsPath, "Restore Preferences from backup '$backupToUse'")) {
    Restore-PreferencesBackup -PreferencesPath $targetPrefsPath -BackupPath $backupToUse
    $result.Mode = 'Rollback'
  }
}

if ($AsJson) {
  $result | ConvertTo-Json -Depth 30
} else {
  Write-Host ""
  Write-Host "Mode: $($result.Mode)" -ForegroundColor Cyan

  Write-Host ""
  Write-Host "Target profile:" -ForegroundColor Cyan
  $result.TargetProfile | Format-List

  if ($result.TemplateProfile) {
    Write-Host ""
    Write-Host "Template profile:" -ForegroundColor Cyan
    $result.TemplateProfile | Format-List
  }

  Write-Host ""
  Write-Host "Preferences file:" -ForegroundColor Cyan
  Write-Host "  $($result.PreferencesPath)"

  Write-Host ""
  Write-Host "Backup folder (default: current folder\backup\<profile name>):" -ForegroundColor Cyan
  Write-Host "  $($result.BackupDir)"

  if ($result.BackupPath) {
    Write-Host ""
    Write-Host "Backup created (original):" -ForegroundColor Green
    Write-Host "  $($result.BackupPath)"
  }
  if ($result.ConvertedPath) {
    Write-Host ""
    Write-Host "Converted file (validated, copied back to profile):" -ForegroundColor Green
    Write-Host "  $($result.ConvertedPath)"
  }

  if ($result.RollbackBackupPath) {
    Write-Host ""
    Write-Host "Rollback uses:" -ForegroundColor Yellow
    Write-Host "  $($result.RollbackBackupPath)"
  }

  Write-Host ""
  Write-Host "Planned actions (Needed = True means it would change something):" -ForegroundColor Cyan
  $result.PlannedActions | Sort-Object Action, Path | Format-Table -AutoSize
}
