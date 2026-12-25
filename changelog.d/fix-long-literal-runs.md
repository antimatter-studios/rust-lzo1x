### Fixed

- **`decompress` accepts literal runs and matches longer than 16 MiB when `max_out` allows them.** It refused them as corrupt, and `compress` can write such a literal run for a large input without repetition.
