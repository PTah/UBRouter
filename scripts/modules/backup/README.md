# Module: backup

Scheduled `ubrouter export` + optional copy to SFTP/SMB.

```yaml
backup:
  schedule:
    enabled: true
    on: daily          # hourly | daily | weekly
    hour: 3
  target: local        # local | sftp | smb
  dest: /var/lib/ubrouter/backups
  keep: 7
```

SFTP/SMB: `/etc/ubrouter/backup.env` (`BACKUP_SFTP_*` / `BACKUP_SMB_*`).
