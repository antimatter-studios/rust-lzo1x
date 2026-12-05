### Added

- **`decompress_with_len` reports how much input the stream used.** It returns
  the output and the number of bytes up to and including the end-of-stream
  marker, so a caller can reject bytes after it, as liblzo does with
  `LZO_E_INPUT_NOT_CONSUMED`. `decompress` still ignores them.
