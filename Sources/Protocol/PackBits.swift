import Foundation

/// PackBits decoder (Apple/TIFF variant) — port of `_packbits_expand` in stream_receiver.py.
///
/// Control byte `n`:
///   - `n < 128`  : copy the next `n + 1` literal bytes
///   - `n > 128`  : repeat the next single byte `257 - n` times
///   - `n == 128` : NOP (skip)
enum PackBits {
    /// Decode `src` (length `srcLen`) into `dst` starting at `dstOffset`, writing at most
    /// `dstLen` bytes. Returns the number of bytes written to `dst`.
    @discardableResult
    static func expand(_ src: UnsafePointer<UInt8>, srcLen: Int,
                       into dst: inout [UInt8], dstOffset: Int, dstLen: Int) -> Int {
        var si = 0
        var di = 0
        dst.withUnsafeMutableBufferPointer { dstBuf in
            let base = dstBuf.baseAddress!
            while si < srcLen && di < dstLen {
                let n = Int(src[si]); si += 1
                if n < 128 {
                    let count = n + 1
                    // memmove-style literal copy
                    memcpy(base + dstOffset + di, src + si, count)
                    si += count
                    di += count
                } else if n != 128 {
                    let count = 257 - n
                    let b = src[si]; si += 1
                    memset(base + dstOffset + di, Int32(b), count)
                    di += count
                }
                // n == 128: NOP — skip
            }
        }
        return di
    }

    /// Convenience wrapper decoding from a `[UInt8]` slice.
    @discardableResult
    static func expand(_ src: [UInt8], srcLen: Int,
                       into dst: inout [UInt8], dstOffset: Int, dstLen: Int) -> Int {
        src.withUnsafeBufferPointer { buf in
            expand(buf.baseAddress!, srcLen: srcLen, into: &dst, dstOffset: dstOffset, dstLen: dstLen)
        }
    }
}
