### Changed

- **The `lzop` tool builds against rust-fs-core 0.7.1, and its release
  publishes a linux-arm64 tarball.** The release workflow calls rust-fs-core
  v0.7.1's release-cli, which packages, runs and attests a linux-arm64 build
  beside the darwin-arm64 and linux-x86_64 ones. The library is unchanged and
  still has no dependencies.
