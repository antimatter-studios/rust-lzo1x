### Fixed

- **The `.lzo` reader reads multi-part archives.** Members written back to back by `lzop`, each header marked `MULTIPART`, are decompressed in order, scanned and totalled with every member's header checksum and block checksums checked.
