# Disk full on a Linux host

## Symptoms
Alert `disk_usage_high` fires above 90% on a volume. Writes fail with "No space left on device".

## Find what is using space
1. Run `df -h` to find the full volume.
2. Run `sudo du -xh --max-depth=2 /var | sort -h | tail -20` to find large directories.
3. Check for deleted files still held open: `sudo lsof +L1`.

## Free space safely
1. Rotate and compress logs: `sudo logrotate -f /etc/logrotate.conf`.
2. Clear the package cache: `sudo apt-get clean`.
3. Restart the process that holds deleted files open, so the kernel releases the space.
4. Never delete files under `/var/lib` by hand; they belong to running services.

## Escalate
If usage is still above 90% after cleanup, raise a sev3 ticket to grow the volume.
