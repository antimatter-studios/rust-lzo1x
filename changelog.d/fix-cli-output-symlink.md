### Security

- **The CLI never follows an output symlink or loses a creation race.** Existing outputs are refused atomically with `create_new` without `-f`, and `-f` writes a private temporary file beside the destination and renames it into place, so a pre-existing symlink is replaced without truncating its target and concurrent creators have exactly one winner.
