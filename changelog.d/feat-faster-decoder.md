### Added

- **`decompress_into` decodes into a buffer the caller keeps.** It replaces the contents of a `Vec` and reuses its allocation, which saves one allocation per block.

### Changed

- **Decompression is about twice as fast.** Matches and literals are copied as blocks instead of byte by byte. Which streams are accepted, and what they decode to, is unchanged.
