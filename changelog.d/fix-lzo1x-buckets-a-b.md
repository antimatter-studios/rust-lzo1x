### Fixed

- **The encoder emits short-distance match buckets A and B.** Matches of length 3..=4 at distance 1..=2048 use bucket B (`0 1 L D D D S S`) and matches of length 5..=8 at distance 1..=2048 use bucket A (`1 L L D D D S S`), carrying inline trailing literals in `SS` and one byte fewer per match than bucket C; matches outside those limits still use bucket C or D.
