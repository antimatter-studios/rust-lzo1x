//! `decompress_with_len` reports how much input the stream used, so a caller
//! can reject bytes after the end-of-stream marker (#60), the way liblzo's
//! `lzo1x_decompress_safe` returns `LZO_E_INPUT_NOT_CONSUMED`.

const TEXT: &[u8] = b"hello hello hello";

#[test]
fn consumed_length_is_the_whole_stream() {
    let stream = lzo1x::compress(TEXT);
    let (out, used) = lzo1x::decompress_with_len(&stream, TEXT.len()).unwrap();
    assert_eq!(out, TEXT);
    assert_eq!(used, stream.len());
}

#[test]
fn trailing_bytes_are_not_counted_as_consumed() {
    let stream = lzo1x::compress(TEXT);
    let mut padded = stream.clone();
    padded.extend_from_slice(&[0xde, 0xad, 0x11, 0x00, 0x00]);
    let (out, used) = lzo1x::decompress_with_len(&padded, TEXT.len()).unwrap();
    assert_eq!(out, TEXT);
    assert_eq!(used, stream.len());
    assert!(used < padded.len(), "a caller can see the trailing bytes");
}

#[test]
fn decompress_stays_lenient() {
    let mut padded = lzo1x::compress(TEXT);
    padded.extend_from_slice(&[0xde, 0xad]);
    assert_eq!(lzo1x::decompress(&padded, TEXT.len()).unwrap(), TEXT);
}

#[test]
fn malformed_input_is_still_an_error() {
    assert!(lzo1x::decompress_with_len(&[0x11], 16).is_err());
}
