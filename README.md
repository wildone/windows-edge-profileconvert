# Edge Profile Inspect / Convert

Inspect and optionally convert a Microsoft Edge profile's **Preferences** JSON for Work/Personal signals. Read-only inspection, or "Personal → Work-like" conversion with backup and rollback.

**Requirements:** Windows, PowerShell 5.1+.

### Process: convert an existing Personal profile to a Work profile

1. **Create a new Work profile** in Edge and sign in with the work account you need.
2. **Get its name or folder name** from the profile shortcut (e.g. right‑click the profile icon in Edge, or check the profile list — the script also shows "Available" names if you pass a wrong one).
3. **Run the script:** first argument = the Personal profile to convert, second = the Work profile to use as the template. Add **-Convert** to apply.
4. **Delete the newly created Work profile** in Edge (the one you used as the template). You no longer need it; the converted profile has the work settings.
5. **Open the converted profile**, click the profile picture, select the account from the dropdown, and click **Sign in**.

Example: convert the profile named "Personal" using the Work profile "Profile 8" as the template:

```powershell
.\EdgeProfile-Inspect.ps1 "Personal" "Profile 8" -Convert
```

---

## EdgeProfile-Inspect.ps1

Inspect a profile, see planned "Personal → Work-like" actions, and optionally convert or rollback.

### Parameters

| Parameter | Required | Description |
|-----------|----------|-------------|
| **ProfileName** | Yes (position 0) | Display name of the Edge profile to inspect/convert/rollback. |
| **WorkTemplateProfileName** | For -Convert | Display name of a known-good Work profile to copy values from. |
| **UserDataDir** | No | Default: `%LOCALAPPDATA%\Microsoft\Edge\User Data` |
| **-BackupRoot** | No | Default: current directory. Backups go to `<BackupRoot>\backup\<profile name>\`. |
| **-Convert** | No | Back up Preferences, then apply Work-like edits. **-Convert** = do it. |
| **-Rollback** | No | Restore from the latest backup in `backup\<profile name>\` (or **-RollbackBackupPath**). **-Rollback** = do it. |
| **-RollbackBackupPath** | No | Restore from this explicit backup file instead of the latest in the backup folder. |
| **-AsJson** | No | Output as JSON. |

- No **-Convert** and no **-Rollback** = inspect only (always safe, no writes).
- **-Convert** and **-Rollback** are mutually exclusive (use one or neither).
- Use **one dash** for parameters (e.g. **-Convert**). Do not use `--Convert`.

### Examples

```powershell
# Inspect + show planned actions (no writes)
.\EdgeProfile-Inspect.ps1 "Personal" "Work"

# Convert (backup and apply)
.\EdgeProfile-Inspect.ps1 "Personal" "Work" -Convert

# Rollback to latest backup
.\EdgeProfile-Inspect.ps1 "Personal" -Rollback

# Rollback from an explicit backup file
.\EdgeProfile-Inspect.ps1 "Personal" -Rollback -RollbackBackupPath "C:\path\to\Preferences.20250205-143022.bak"

# Different backup root
.\EdgeProfile-Inspect.ps1 "Personal" "Work" -Convert -BackupRoot "D:\backups"
```

### Profile name

Use the **display name** shown in Edge (e.g. "Personal", "Work", "Tennis AU") or the **folder name** (e.g. "Default", "Profile 5"). The script resolves the profile via `Local State`.

### Backup files

- **Default location:** `<current folder>\backup\<profile name>\`. Override with **-BackupRoot**.
- **Convert** copies the original to `Preferences.<timestamp>.bak`, writes the converted JSON to `Preferences.<timestamp>.converted`, validates it (not 0 bytes, valid JSON), then copies `.converted` back to the profile folder. You keep both `.bak` (original) and `.converted` (validated converted) per run.
- **Rollback** (without **-RollbackBackupPath**) uses the **most recent** `Preferences.*.bak` in that folder.

---

## Disclaimer

This is an **unsupported hack** that edits Edge profile state. Use at your own risk. Always close Edge before converting or rolling back.
