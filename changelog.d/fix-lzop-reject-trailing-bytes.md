### Fixed

- **The `.lzo` reader refuses bytes after a compressed block's end-of-stream marker.** A
  compressed block whose stream ends before its declared compressed length is reported as
  malformed instead of being accepted with the tail ignored, matching the reference tool.
