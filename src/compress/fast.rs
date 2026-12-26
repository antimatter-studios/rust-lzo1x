//! A faster search than the parent module's, for slightly larger output.

use super::{
    MAX_BOOTSTRAP_LITERALS, MAX_BUCKET_C_DISTANCE, MAX_DISTANCE, MAX_INLINE_LITERALS,
    MAX_SHORT_MATCH_DISTANCE, MIN_TRAILING_LITERALS,
};
use crate::{LONG_MATCH_DISTANCE_BASE, ZERO_RUN_INCREMENT};

/// A three-byte match saves one byte at best and often splits a literal run,
/// which costs that byte again.
const MIN_MATCH: usize = 4;

/// Smaller than in the parent module, because every piece clears the table.
const HASH_BITS: u32 = 12;

/// The input is searched in pieces of this size, so that every distance is
/// valid and every position fits in 16 bits.
const PIECE: usize = MAX_DISTANCE + 1;

/// The search moves `misses / 32` bytes after a miss. Starting above 32 is
/// about 5 % faster, for a point more in size.
const FIRST_MISS: usize = 44;

/// Shorter literal runs copy this many bytes too, which saves a call to
/// `memcpy`.
const SHORT_COPY: usize = 16;

/// Compress `input` into `out`, about twice as fast as [`compress`]. The
/// result is typically 5 to 8 % larger, and about 20 % on short numeric
/// records.
///
/// Replaces the contents of `out` and reuses its allocation.
///
/// [`compress`]: crate::compress
///
/// ```
/// let data = b"the quick brown fox ".repeat(20);
/// let mut packed = Vec::new();
/// lzo1x::compress_fast_into(&data, &mut packed);
/// assert!(packed.len() < data.len());
/// assert_eq!(lzo1x::decompress(&packed, data.len()).unwrap(), data);
/// ```
pub fn compress_fast_into(input: &[u8], out: &mut Vec<u8>) {
    out.clear();
    out.resize(max_len(input.len()) + SHORT_COPY, 0);
    let mut stream = Stream { out, len: 0 };
    let mut literal_start = 0;
    for start in (0..input.len()).step_by(PIECE) {
        let end = input.len().min(start + PIECE);
        literal_start = encode_piece(&mut stream, &input[..end], start, literal_start);
    }
    stream.literals(input, literal_start, input.len());
    stream.bytes([0x11, 0x00, 0x00]); // the end-of-stream marker
    let len = stream.len;
    out.truncate(len);
}

/// Upper bound on the stream for `len` bytes of input.
///
/// A match of `m >= 4` bytes takes at most `m - 1`. A literal run of `n`
/// bytes takes `n`, plus one from `n = 4`, plus another from `n = 19` and per
/// 255 after that. So a match and the run behind it grow by at most one byte
/// per 23 (4 + 19) of input. The first run has no match before it and grows
/// by two at most, plus its share; the end marker is three.
const fn max_len(len: usize) -> usize {
    len + len / 23 + 5
}

fn load<const N: usize>(input: &[u8], at: usize) -> Option<[u8; N]> {
    input.get(at..at + N)?.try_into().ok()
}

/// Returns the start of the literals after the last match.
fn encode_piece(
    stream: &mut Stream,
    input: &[u8],
    start: usize,
    mut literal_start: usize,
) -> usize {
    let piece = &input[start..];
    let piece = &piece[..piece.len().saturating_sub(MIN_TRAILING_LITERALS)];
    // An empty entry reads as position 0, a valid candidate for `pos >= 1`.
    let mut table = [0u16; 1 << HASH_BITS];
    let mut pos = 1;
    let mut misses = FIRST_MISS;
    while let Some(key) = load(piece, pos) {
        let slot = u32::from_le_bytes(key).wrapping_mul(0x9E37_79B1) >> (32 - HASH_BITS);
        let candidate = table[slot as usize] as usize;
        table[slot as usize] = pos as u16;
        if load(piece, candidate) != Some(key) {
            pos += misses / 32;
            misses += 1;
            continue;
        }

        let len = MIN_MATCH + common_length(piece, candidate + MIN_MATCH, pos + MIN_MATCH);
        stream.literals(input, literal_start, start + pos);
        stream.back_reference(len, pos - candidate);
        pos += len;
        literal_start = start + pos;
        misses = FIRST_MISS;
    }
    literal_start
}

/// How many bytes at `a` and `b` agree, where `a < b`.
fn common_length(input: &[u8], a: usize, b: usize) -> usize {
    let mut len = 0;
    while let (Some(x), Some(y)) = (load(input, a + len), load(input, b + len)) {
        let diff = u64::from_le_bytes(x) ^ u64::from_le_bytes(y);
        if diff != 0 {
            return len + (diff.trailing_zeros() / 8) as usize;
        }
        len += 8;
    }
    while b + len < input.len() && input[a + len] == input[b + len] {
        len += 1;
    }
    len
}

/// `out` is long enough for the worst case, see [`max_len`].
struct Stream<'a> {
    out: &'a mut [u8],
    len: usize,
}

impl Stream<'_> {
    fn bytes<const N: usize>(&mut self, bytes: [u8; N]) {
        self.out[self.len..self.len + N].copy_from_slice(&bytes);
        self.len += N;
    }

    #[inline(always)]
    fn literals(&mut self, input: &[u8], start: usize, end: usize) {
        let n = end - start;
        if n == 0 {
            return;
        }
        if self.len == 0 && n <= MAX_BOOTSTRAP_LITERALS {
            self.bytes([(n + 17) as u8]);
        } else if n <= MAX_INLINE_LITERALS {
            // The SS bits of the match before.
            self.out[self.len - 2] |= n as u8;
        } else if n <= 18 {
            self.bytes([(n - 3) as u8]);
        } else {
            self.bytes([0]);
            self.len = length_extension(self.out, self.len, n - 18);
        }
        let to = self.len;
        self.len += n;
        if n <= SHORT_COPY {
            if let Some(block) = load::<SHORT_COPY>(input, start) {
                self.out[to..to + SHORT_COPY].copy_from_slice(&block);
                return;
            }
        }
        self.out[to..to + n].copy_from_slice(&input[start..end]);
    }

    #[inline(always)]
    fn back_reference(&mut self, len: usize, dist: usize) {
        debug_assert!(len >= MIN_MATCH);
        debug_assert!((1..=MAX_DISTANCE).contains(&dist));

        if dist <= MAX_SHORT_MATCH_DISTANCE && len <= 8 {
            // Buckets A and B.
            let distance = dist - 1;
            let command = ((len - 1) << 5) | ((distance & 7) << 2);
            self.bytes([command as u8, (distance >> 3) as u8]);
            return;
        }
        // Buckets C and D.
        let (command, longest, distance) = if dist <= MAX_BUCKET_C_DISTANCE {
            (0x20, 33, dist - 1)
        } else {
            let offset = dist - LONG_MATCH_DISTANCE_BASE;
            (0x10 | ((offset >> 14) << 3), 9, offset & 0x3FFF)
        };
        if len <= longest {
            self.bytes([(command | (len - 2)) as u8]);
        } else {
            self.bytes([command as u8]);
            self.len = length_extension(self.out, self.len, len - longest);
        }
        self.bytes(((distance << 2) as u16).to_le_bytes());
    }
}

/// Write the zero-run extension for `remainder` at `at`, return its end.
fn length_extension(out: &mut [u8], at: usize, remainder: usize) -> usize {
    let zeros = (remainder - 1) / ZERO_RUN_INCREMENT;
    out[at..at + zeros].fill(0);
    out[at + zeros] = (remainder - zeros * ZERO_RUN_INCREMENT) as u8;
    at + zeros + 1
}

#[cfg(test)]
mod tests {
    use super::super::tests::round_trip;
    use super::*;

    fn noise(len: usize, mut state: u32) -> Vec<u8> {
        std::iter::repeat_with(|| {
            state = state.wrapping_mul(1103515245).wrapping_add(12345);
            (state >> 16) as u8
        })
        .take(len)
        .collect()
    }

    #[test]
    fn inputs_around_the_piece_size_round_trip() {
        for len in PIECE - 5..PIECE + 9 {
            round_trip(&noise(len, 3));
            round_trip(&vec![9; len]);
            round_trip(&b"some text, ".repeat(2 * len / 11));
        }
    }

    #[test]
    fn no_token_grows_by_more_than_max_len_allows() {
        let input = vec![b'x'; 1100];
        for run in 0..input.len() {
            let mut out = vec![0; 1200];
            let mut first = Stream {
                out: &mut out,
                len: 0,
            };
            first.literals(&input, 0, run);
            assert!(first.len <= run + run / 23 + 2, "first run of {run}");

            for len in [4, 5, 8, 9, 10, 33, 34, 264, 265, 288, 289] {
                for dist in [1, 2048, 2049, 16384, 16385, MAX_DISTANCE] {
                    let mut stream = Stream {
                        out: &mut out,
                        len: 0,
                    };
                    stream.back_reference(len, dist);
                    stream.literals(&input, 0, run);
                    assert!(
                        23 * stream.len <= 24 * (len + run),
                        "a run of {run} after a match of {len} at {dist} takes {}",
                        stream.len
                    );
                }
            }
        }
    }

    #[test]
    fn the_contents_of_the_buffer_are_replaced() {
        let input = b"abcabcabcabc-abcabcabcabc".repeat(3);
        let mut fresh = Vec::new();
        compress_fast_into(&input, &mut fresh);
        let mut used = vec![0xFF; 1000];
        compress_fast_into(&input, &mut used);
        assert_eq!(used, fresh);
    }
}
