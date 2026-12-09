# Module: hardening

- `services.unattended_upgrades` → enable/disable `unattended-upgrades`
- `services.fail2ban` → jail `ubrouter-ssh.local` (sshd via systemd backend)

Y→N removes ubrouter jail; disables fail2ban if no other jails remain.
