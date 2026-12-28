### Security

- **Restoring an archive applies only permission bits.** A `.lzo` header's
  setuid, setgid and sticky bits are ignored when creating the output file,
  so restoring an archive cannot grant them.
