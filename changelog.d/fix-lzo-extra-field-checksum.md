### Fixed

- **The `.lzo` reader verifies the extra field's checksum and rejects a declared length above 64 MiB.** A damaged extra field returns `FileError::Checksum` naming the extra field, and a length above `MAX_BLOCK` returns `FileError::Header` before any payload is read.
