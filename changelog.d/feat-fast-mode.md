### Added

- **`compress_fast_into` trades size for speed.** It compresses short blocks two to three times as fast as `compress`, with output that is typically 5 to 8 % larger (about 20 % on short numeric records), into a `Vec` the caller keeps. `compress` and the command-line tool are unchanged.
