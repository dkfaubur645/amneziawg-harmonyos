/**
 * Curve25519 ECDH implementation for HarmonyOS (ArkTS).
 *
 * This is a self-contained implementation used for key generation in the UI.
 * The real Curve25519 computation also happens in the native C library
 * (libwg-go.so) via NAPI, but this class must produce correct results for
 * UI-only key generation.
 *
 * Ported from the WireGuard/AmneziaWG Android Curve25519.java and
 * refactored for full ArkTS compliance:
 *
 *  - 26-bit limb representation stored in plain `number[]` arrays instead of
 *    typed arrays, because ArkTS typed arrays do not support 64-bit values.
 *    (10 limbs cover the 255-bit field, 20 limbs a 510-bit product.)
 *  - No `Int64Array`, no reserved-word parameter names, no `for...in` loops
 *    and no `in` operator (arkts-no-in).
 *  - Proper Montgomery ladder with constant-time conditional swaps
 *    (arithmetic masks instead of branches).
 *  - Field inversion via the binary extended Euclidean algorithm instead of
 *    254 repeated squarings.
 *
 * Field arithmetic notes (important):
 *  - Every carry/borrow extraction of the form `(x - (x & MASK26)) / 2^26`
 *    uses exact division `Math.floor(...) / 67108864` instead of `>>> 26`,
 *    because `>>>` converts to uint32 first and would truncate carries for
 *    values >= 2^32 (which occur in the schoolbook multiplication, whose
 *    partial sums reach 2^52). All such values are exact multiples of 2^26
 *    and < 2^53, so the division is exact.
 *  - `reduce`/`reduceQuick`/`sub`/`add` follow the Java reference
 *    (noise-java / arduinolibs) line for line.
 *
 * Algorithm notes (the five bugs fixed during the HarmonyOS port):
 *  1. pack(): the 4-byte-window version shifted `bytes[idx] << (bitOffset +
 *     k*8)` up to 31 and dropped the carry out of limb 9, corrupting any
 *     input with bit 255 set. Fixed with the Java per-byte loop plus two
 *     reduceQuick passes.
 *  2. cswap(): the cross-assign form `t = x2^m; x2 = x3^m; x3 = t` cancels
 *     the swap when the mask is nonzero. Fixed with the xor form
 *     `dummy = m & (x2^x3); x2 ^= dummy; x3 ^= dummy`.
 *  3. cswap semantics: per-bit `cswap(k_t, ...)` is wrong; RFC 7748 / Java
 *     use the xor-accumulated pattern `swap ^= k_t; cswap(swap, ...);
 *     swap = k_t` plus a final cswap after the loop.
 *  4. Scalar clamp: the ladder must process the CLAMPED scalar
 *     (k[0] &= 248, k[31] = (k[31] & 127) | 64), like WireGuard's
 *     curve25519_clamp_secret. The Java reference achieves the same with
 *     its bit schedule (s[31] at bits 6..0, s[0] & 0xF8). Without the
 *     clamp, keys with a nonzero low bit of byte 0 give wrong results.
 *  5. u-coordinate mask: RFC 7748 section 5 requires masking the most
 *     significant bit of the final u byte (u[31] &= 0x7f), which WireGuard
 *     does via its 51-bit limb shift.
 *  6. Ladder formulas (Java / RFC 7748 section 5 set): x_2 = AA*BB,
 *     z_2 = E*(AA + a24*E), x_3 = (DA+CB)^2, z_3 = x_1*(DA-CB)^2, with
 *     x_3 initialized to x_1 (NOT x_1 + 1), and the final result is
 *     x_2 * z_2^{-1} (RFC 7748: "Return x_2 * (z_2^(p - 2))"; the Java
 *     reference's `recip(z_3, z_2)` stores z_2^(p-2) into z_3 because
 *     recip(result, x) has the arguments in (result, x) order).
 *
 * References: RFC 7748, http://cr.yp.to/ecdh.html
 */

/** Number of 26-bit limbs needed to hold a 255-bit field element. */
const NUM_LIMBS_255BIT: number = 10;

/** Number of 26-bit limbs needed to hold a 510-bit product. */
const NUM_LIMBS_510BIT: number = 20;

/** Base mask for a 26-bit limb. */
const MASK26: number = 0x3ffffff;

/** 2^26, used for exact carry extraction. */
const POW26: number = 67108864;

/** a24 = 121665 for Curve25519 (a24 = (a - 2) / 4 with a = 486662). */
const A24: number = 121665;

/**
 * Extract the carry out of a 26-bit limb: given `sum` with `lo = sum & MASK26`,
 * returns `(sum - lo) / 2^26`. Exact for all `sum < 2^53`.
 */
function carryOf(sum: number, lo: number): number {
  return Math.floor((sum - lo) / POW26);
}

/**
 * Curve25519 scalar multiplication.
 *
 * Field elements are represented as little-endian arrays of 26-bit limbs
 * (values in [0, 2^26)). All arithmetic is performed modulo
 * p = 2^255 - 19.
 */
export class Curve25519 {
  // ------------------------------------------------------------------
  // Public API
  // ------------------------------------------------------------------

  /**
   * Perform a scalar multiplication.
   *
   * When `u` is null, computes `out = scalar * basepoint` where the
   * basepoint is the standard Curve25519 basepoint with u-coordinate 9.
   * Otherwise computes `out = scalar * u`.
   *
   * The scalar is clamped (bits 0-2 cleared, bit 254 set, bit 255 cleared)
   * as per RFC 7748. The result is written as 32 little-endian bytes at
   * `out[outOffset]`.
   *
   * @param out        output buffer receiving the 32-byte result.
   * @param outOffset  byte offset within `out` where the result is written.
   * @param scalar     32-byte little-endian scalar.
   * @param u          32-byte little-endian u-coordinate, or null for the
   *                   standard basepoint (u = 9).
   */
  eval(out: Uint8Array, outOffset: number, scalar: Uint8Array, u: Uint8Array | null): void {
    // Clamp the scalar exactly like WireGuard's curve25519_clamp_secret /
    // RFC 7748 decodeScalar25519: clear bits 0-2 of byte 0, clear bit 255 and
    // set bit 254 of byte 31. This makes the raw-scalar ladder equivalent to
    // the Java reference's bit schedule (which reads s[31] at bits 6..0 and
    // s[0] at bits 7..3 with the low 3 bits masked off by `s[0] & 0xF8`).
    // Without the clamp, keys whose byte 0 has a nonzero low bit produce a
    // different result than WireGuard/OpenSSL.
    const clamped: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 32; i++) {
      clamped[i] = scalar[i];
    }
    clamped[0] &= 248;
    clamped[31] = (clamped[31] & 127) | 64;

    // x-coordinate of the u-input, as 10 26-bit limbs.
    const x1: number[] = new Array<number>(NUM_LIMBS_255BIT);
    if (u !== null) {
      // RFC 7748 section 5: X25519 implementations MUST mask the most
      // significant bit of the final byte of the u-coordinate
      // (decodeUCoordinate: u[31] &= 0x7f). WireGuard's format_fexpand does
      // the same via its 51-bit limb shift. (The Java reference instead
      // folds bit 255 back with a factor of 19 via reduceQuick; the two
      // differ only when u[31] has bit 255 set, which never happens for
      // real X25519 outputs.)
      const uMasked: Uint8Array = new Uint8Array(32);
      for (let i = 0; i < 32; i++) {
        uMasked[i] = u[i];
      }
      uMasked[31] &= 0x7f;
      this.pack(uMasked, x1);
    } else {
      // Standard basepoint: u = 9.
      for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
        x1[i] = 0;
      }
      x1[0] = 9;
    }

    // Montgomery ladder state (x:z projective coordinates), initialized
    // exactly like the Java reference (Curve25519.eval):
    //   x_2 = 1, z_2 = 0            (the point at infinity)
    //   x_3 = x_1, z_3 = 1          (the input point; NOT x_1 + 1)
    const x2: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const z2: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const x3: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const z3: number[] = new Array<number>(NUM_LIMBS_255BIT);

    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      x2[i] = 0;
      z2[i] = 0;
      x3[i] = 0;
      z3[i] = 0;
    }
    this.copy(x1, x3);
    x2[0] = 1;
    z3[0] = 1;

    // Temporary buffers reused by the ladder step.
    const a: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const b: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const c: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const d: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const e: number[] = new Array<number>(NUM_LIMBS_255BIT);
    const f: number[] = new Array<number>(NUM_LIMBS_255BIT);

    // Run the ladder over the 255 bits of the clamped scalar, MSB first.
    // Bit 255 is always 0 after clamping, bit 254 is always 1, so starting at
    // bit 254 with the initialized state is correct.
    //
    // The conditional swap uses the RFC 7748 / Java xor-accumulated pattern:
    //   swap ^= k_t;  cswap(swap, ...);  swap = k_t;
    // i.e. the swap state accumulates the XOR of consecutive key bits, so a
    // point is swapped only when the running parity of the bits seen so far
    // is odd. A naive per-bit swap (`cswap(k_t, ...)`) is NOT equivalent and
    // produces wrong results whenever two consecutive key bits are equal.
    // The mask must be computed ONCE per limb and XORed into both values:
    //   dummy = swap & (x2 ^ x3);  x2 ^= dummy;  x3 ^= dummy;
    let swap: number = 0;
    for (let bit = 254; bit >= 0; bit--) {
      // Extract bit `bit` of the clamped scalar (bit 0 = LSB of byte 0).
      // Bit 254 is already forced to 1 by the clamp above.
      const byteIndex: number = (bit - bit % 8) / 8;
      const bitIndex: number = bit % 8;
      const bitValue: number = (clamped[byteIndex] >>> bitIndex) & 1;

      // Xor-accumulated conditional swap (see above). `swap` is 0 or 1; the
      // limb mask is -swap (all bits set when swapping).
      swap = swap ^ bitValue;
      const mask: number = -swap;
      for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
        const dummyX: number = mask & (x2[i] ^ x3[i]);
        x2[i] = x2[i] ^ dummyX;
        x3[i] = x3[i] ^ dummyX;
        const dummyZ: number = mask & (z2[i] ^ z3[i]);
        z2[i] = z2[i] ^ dummyZ;
        z3[i] = z3[i] ^ dummyZ;
      }
      swap = bitValue;

      // Montgomery ladder differential addition / doubling (see ladderStep).
      this.ladderStep(x1, x2, z2, x3, z3, a, b, c, d, e, f);
    }

    // Final conditional swap (RFC 7748: cswap(swap, ...) after the loop).
    {
      const mask: number = -swap;
      for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
        const dummyX: number = mask & (x2[i] ^ x3[i]);
        x2[i] = x2[i] ^ dummyX;
        x3[i] = x3[i] ^ dummyX;
        const dummyZ: number = mask & (z2[i] ^ z3[i]);
        z2[i] = z2[i] ^ dummyZ;
        z3[i] = z3[i] ^ dummyZ;
      }
    }

    // Recover the affine x-coordinate. RFC 7748 section 5 ends with
    //   Return x_2 * (z_2^(p - 2))
    // i.e. result = x_2 * z_2^{-1} (z_2 is the denominator after the final
    // conditional swap). The Java reference achieves the same with
    //   recip(z_3, z_2);  mul(x_2, x_2, z_3);
    // where `recip(result, x)` stores x^(p-2) into `result` (the argument
    // order is (result, x), not (x, result)).
    const zInv: number[] = new Array<number>(NUM_LIMBS_255BIT);
    this.invert(z2, zInv);

    const resultX: number[] = new Array<number>(NUM_LIMBS_255BIT);
    this.fieldMul(x2, zInv, resultX);

    // Pack the 26-bit limbs back into 32 little-endian bytes.
    this.unpack(resultX, out, outOffset);
  }

  // ------------------------------------------------------------------
  // Ladder step
  // ------------------------------------------------------------------

  /**
   * One Montgomery ladder differential addition / doubling step.
   *
   * Uses the Java reference / RFC 7748 section 5 formula set:
   *   A   = x_2 + z_2
   *   AA  = A^2
   *   B   = x_2 - z_2
   *   BB  = B^2
   *   E   = AA - BB
   *   C   = x_3 + z_3
   *   D   = x_3 - z_3
   *   DA  = D * A
   *   CB  = C * B
   *   x_3 = (DA + CB)^2
   *   z_3 = x_1 * (DA - CB)^2
   *   x_2 = AA * BB
   *   z_2 = E * (AA + a24 * E)
   *
   * Register plan (all 26-bit limb arrays). B must survive until CB = C*B,
   * and BB until x_2 = AA*BB; AA until G, E until z_2; DA and CB until
   * x_3/z_3:
   *   a = A  -> DA (D*A) -> DA+CB -> x_3
   *   b = B  -> x_2 = AA*BB (stored immediately)
   *   c = C  -> CB (C*B) -> DA-CB -> z_3
   *   d = D  -> E = AA-BB (D freed)
   *   e = AA -> G = AA + a24*E (in place)
   *   f = BB -> z_2 = E*G (stored immediately)
   */
  private ladderStep(
    x1: number[], x2: number[], z2: number[], x3: number[], z3: number[],
    a: number[], b: number[], c: number[], d: number[], e: number[], f: number[]
  ): void {
    // A = x_2 + z_2          -> a
    this.fieldAdd(x2, z2, a);
    // B = x_2 - z_2          -> b
    this.fieldSub(x2, z2, b);
    // C = x_3 + z_3          -> c
    this.fieldAdd(x3, z3, c);
    // D = x_3 - z_3          -> d
    this.fieldSub(x3, z3, d);

    // AA = A^2               -> e
    this.square(a, e);
    // BB = B^2               -> f (B kept for CB)
    this.square(b, f);

    // DA = D * A             -> a (A free after AA and DA)
    this.fieldMul(d, a, a);
    // E = AA - BB            -> d (D freed; a=DA, f=BB, e=AA alive)
    this.fieldSub(e, f, d);
    // CB = C * B             -> c (C and B freed)
    this.fieldMul(c, b, c);

    // x_2 = AA * BB          -> b (BB freed), stored immediately
    this.fieldMul(e, f, b);
    this.copy(b, x2);

    // G   = AA + a24 * E     -> e (in place on AA; AA not needed again)
    this.fieldAddScalarMul(d, e, A24);
    // z_2 = E * G            -> f (E freed), stored immediately
    this.fieldMul(d, e, f);
    this.copy(f, z2);

    // x_3 = (DA + CB)^2      -> f (f free after z_2 was stored)
    this.fieldAdd(a, c, f);
    this.square(f, f);
    this.copy(f, x3);

    // z_3 = x_1 * (DA - CB)^2 -> c (DA and CB freed)
    this.fieldSub(a, c, c);
    this.square(c, c);
    this.fieldMul(x1, c, c);
    this.copy(c, z3);
  }

  // ------------------------------------------------------------------
  // Field arithmetic (26-bit limbs, mod p = 2^255 - 19)
  // ------------------------------------------------------------------

  /** c = a + b (mod p), fully reduced. */
  private fieldAdd(a: number[], b: number[], c: number[]): void {
    let carry: number = a[0] + b[0];
    c[0] = carry & MASK26;
    for (let i = 1; i < NUM_LIMBS_255BIT; i++) {
      carry = carryOf(carry, c[i - 1]) + a[i] + b[i];
      c[i] = carry & MASK26;
    }
    this.reduceQuick(c);
  }

  /** c = a - b (mod p), fully reduced. */
  private fieldSub(a: number[], b: number[], c: number[]): void {
    let borrow: number = 0;
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      borrow = a[i] - b[i] - ((borrow >> 26) & 1);
      c[i] = borrow & MASK26;
    }
    // If we had a borrow, the result went negative; add 19 back (trial
    // subtraction of p) to make it positive again.
    borrow = c[0] - ((-((borrow >> 26) & 1)) & 19);
    c[0] = borrow & MASK26;
    for (let i = 1; i < NUM_LIMBS_255BIT; i++) {
      borrow = c[i] - ((borrow >> 26) & 1);
      c[i] = borrow & MASK26;
    }
    c[NUM_LIMBS_255BIT - 1] &= 0x001fffff;
  }

  /** c = a * a (mod p), fully reduced. */
  private square(a: number[], c: number[]): void {
    this.fieldMul(a, a, c);
  }

  /** c = a * b (mod p), fully reduced. */
  private fieldMul(a: number[], b: number[], c: number[]): void {
    // Schoolbook multiplication into a 510-bit (20-limb) temporary.
    const t: number[] = new Array<number>(NUM_LIMBS_510BIT);
    for (let i = 0; i < NUM_LIMBS_510BIT; i++) {
      t[i] = 0;
    }
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      let carry: number = 0;
      const ai: number = a[i];
      for (let j = 0; j < NUM_LIMBS_255BIT; j++) {
        const prod: number = ai * b[j];
        const sum: number = t[i + j] + prod + carry;
        const lo: number = sum & MASK26;
        carry = carryOf(sum, lo);
        t[i + j] = lo;
      }
      let idx: number = i + NUM_LIMBS_255BIT;
      while (carry !== 0 && idx < NUM_LIMBS_510BIT) {
        const sum: number = t[idx] + carry;
        const lo: number = sum & MASK26;
        carry = carryOf(sum, lo);
        t[idx] = lo;
        idx++;
      }
    }
    // Propagate carries through all 20 limbs, converting to 26-bit words.
    const t2: number[] = new Array<number>(NUM_LIMBS_510BIT);
    let v: number = t[0];
    t2[0] = v & MASK26;
    for (let i = 1; i < NUM_LIMBS_510BIT; i++) {
      v = carryOf(v, v & MASK26) + t[i];
      t2[i] = v & MASK26;
    }
    // Reduce modulo p = 2^255 - 19.
    this.reduce(c, t2, NUM_LIMBS_255BIT);
  }

  /**
   * Reduce a 20-limb number modulo p = 2^255 - 19 (Java `reduce`).
   *
   * Computes (x mod 2^255) + ((x / 2^255) * 19), which yields either the
   * answer or a value of the form "answer + j * (2^255 - 19)". The top 5
   * bits of limb 9 are folded in with a factor of 2^5 = 32 first.
   *
   * @param result output (10 limbs, fully reduced after reduceQuick).
   * @param x      value to reduce (modified in place).
   * @param size   number of limbs in the high-order half of x.
   */
  private reduce(result: number[], x: number[], size: number): void {
    let carry: number = 0;
    let limb: number = x[NUM_LIMBS_255BIT - 1] >> 21;
    x[NUM_LIMBS_255BIT - 1] &= 0x001fffff;
    for (let index = 0; index < size; index++) {
      limb += x[NUM_LIMBS_255BIT + index] << 5;
      carry += (limb & MASK26) * 19 + x[index];
      x[index] = carry & MASK26;
      limb = carryOf(limb, limb & MASK26);
      carry = carryOf(carry, carry & MASK26);
    }
    if (size < NUM_LIMBS_255BIT) {
      // The high-order half is short (e.g. for mulA24); propagate the carry
      // through the rest of the low-order part.
      for (let index = size; index < NUM_LIMBS_255BIT; index++) {
        carry += x[index];
        x[index] = carry & MASK26;
        carry = carryOf(carry, carry & MASK26);
      }
    }
    // The "j" value may still be too large due to the final carry-out; repeat
    // the reduction. j is between 0 and 19, so the carry we care about is in
    // the top 5 bits of the highest limb of the bottom half.
    carry = (x[NUM_LIMBS_255BIT - 1] >> 21) * 19;
    x[NUM_LIMBS_255BIT - 1] &= 0x001fffff;
    for (let index = 0; index < NUM_LIMBS_255BIT; index++) {
      carry += x[index];
      result[index] = carry & MASK26;
      carry = carryOf(carry, carry & MASK26);
    }
    // "x" is either the answer or the answer plus (2^255 - 19); perform a
    // trial subtraction to complete the reduction.
    this.reduceQuick(result);
  }

  /**
   * Reduces a number modulo p where it is known that only 1 trial subtraction
   * is needed (Java `reduceQuick`).
   */
  private reduceQuick(x: number[]): void {
    // Trial subtraction of (2^255 - 19): add 19, then subtract 2^255.
    let carry: number = 19;
    const t2: number[] = new Array<number>(NUM_LIMBS_255BIT);
    for (let index = 0; index < NUM_LIMBS_255BIT; index++) {
      carry += x[index];
      t2[index] = carry & MASK26;
      carry = carryOf(carry, carry & MASK26);
    }
    // If there was a borrow, x is the correct answer; otherwise t2 is.
    // Select without branching: borrow occurs if bit 21 of t2[9] is zero.
    const mask: number = -((t2[NUM_LIMBS_255BIT - 1] >> 21) & 1);
    const nmask: number = ~mask;
    t2[NUM_LIMBS_255BIT - 1] &= 0x001fffff;
    for (let index = 0; index < NUM_LIMBS_255BIT; index++) {
      x[index] = (x[index] & nmask) | (t2[index] & mask);
    }
  }

  /** Raw addition: c = a + b with carry propagation but WITHOUT the final
   *  mod-p fold. Used during the binary-Euclidean halving where the sum is
   *  guaranteed to fit (< 2^256) and a plain bit-shift follows.
   */
  private addRaw(a: number[], b: number[], c: number[]): void {
    let carry: number = 0;
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      const sum: number = a[i] + b[i] + carry;
      const lo: number = sum & MASK26;
      carry = carryOf(sum, lo);
      c[i] = lo;
    }
    // Any remaining carry fits in limb 9's upper bits (sum < 2^256 < 2^260),
    // but propagate it for safety.
    let i: number = 0;
    while (carry !== 0 && i < NUM_LIMBS_255BIT) {
      const sum: number = c[i] + carry;
      const lo: number = sum & MASK26;
      carry = carryOf(sum, lo);
      c[i] = lo;
      i++;
    }
  }

  /** c = c + a * a24 (mod p) for a small integer scalar a24. */
  private fieldAddScalarMul(a: number[], c: number[], a24: number): void {
    // t = a * a24 (11 limbs), then reduce(t) and add to c.
    const t: number[] = new Array<number>(NUM_LIMBS_255BIT + 1);
    let carry: number = 0;
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      carry += a[i] * a24;
      t[i] = carry & MASK26;
      carry = carryOf(carry, carry & MASK26);
    }
    t[NUM_LIMBS_255BIT] = carry & MASK26;
    // Reduce t modulo p (t has 11 limbs; the high-order half is 1 limb).
    const tReduced: number[] = new Array<number>(NUM_LIMBS_255BIT);
    this.reduce(tReduced, t, 1);
    // c = c + tReduced (mod p)
    let carry2: number = 0;
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      const sum: number = c[i] + tReduced[i] + carry2;
      const lo: number = sum & MASK26;
      carry2 = carryOf(sum, lo);
      c[i] = lo;
    }
    if (carry2 !== 0) {
      // carry * 2^255 = carry * 19 (mod p)
      let extra: number = carry2 * 19;
      let i: number = 0;
      while (extra !== 0 && i < NUM_LIMBS_255BIT) {
        const sum: number = c[i] + extra;
        const lo: number = sum & MASK26;
        extra = carryOf(sum, lo);
        c[i] = lo;
        i++;
      }
    }
    this.reduceQuick(c);
  }

  // ------------------------------------------------------------------
  // Packing / unpacking
  // ------------------------------------------------------------------

  /**
   * Pack 32 little-endian bytes into 10 26-bit limbs (little-endian).
   * The resulting limbs are fully reduced (each < 2^26).
   *
   * Ported byte-for-byte from the Java reference (Curve25519.java eval):
   * each source byte is placed into the limb that covers its low bit, and a
   * byte that straddles a limb boundary is split across two limbs. The
   * 11th-limb overflow produced by the straddle at byte 31 (bits 248..255,
   * of which bits 255..234 land in limb 9 and bits 259..256 would land in
   * limb 10) is folded back into the field with two reduceQuick passes,
   * exactly like the Java code.
   *
   * (The previous 4-byte-window implementation shifted `bytes[idx]` by up to
   * 31 bits and silently dropped the carry out of limb 9, corrupting every
   * input whose top byte set bit 255 — i.e. most public keys.)
   */
  private pack(bytes: Uint8Array, limbs: number[]): void {
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      limbs[i] = 0;
    }
    for (let index = 0; index < 32; index++) {
      const bit: number = (index * 8) % 26;
      const word: number = Math.floor((index * 8) / 26);
      const value: number = bytes[index] & 0xff;
      if (bit <= (26 - 8)) {
        limbs[word] |= value << bit;
      } else {
        limbs[word] |= value << bit;
        limbs[word] &= MASK26;
        limbs[word + 1] |= value >> (26 - bit);
      }
    }
    // Fold the 11th-limb overflow (Java does exactly two reduceQuick calls).
    this.reduceQuick(limbs);
    this.reduceQuick(limbs);
  }

  /**
   * Unpack 10 26-bit limbs into 32 little-endian bytes, writing them at
   * `bytes[offset + i]`. The input limbs must be fully reduced (mod p).
   */
  private unpack(limbs: number[], bytes: Uint8Array, offset: number): void {
    for (let i = 0; i < 32; i++) {
      const startBit: number = i * 8;
      const limbIndex: number = (startBit - startBit % 26) / 26;
      const bitOffset: number = startBit - limbIndex * 26;
      let value: number = (limbs[limbIndex] >>> bitOffset) & 0xff;
      if (bitOffset > 18 && limbIndex + 1 < NUM_LIMBS_255BIT) {
        value |= (limbs[limbIndex + 1] << (26 - bitOffset)) & 0xff;
      }
      bytes[offset + i] = value & 0xff;
    }
  }

  // ------------------------------------------------------------------
  // Inversion (binary extended Euclidean algorithm)
  // ------------------------------------------------------------------

  /**
   * Modular inverse modulo p = 2^255 - 19 using the binary extended
   * Euclidean algorithm. This uses only shifts, additions and subtractions
   * on 26-bit limbs (no full multiplications), so it is far cheaper than
   * the naive 254-iteration double-multiply approach.
   *
   * Algorithm (Cohen, "A Course in Computational Algebraic Number Theory",
   * binary extended Euclidean): maintain
   *   s * z + t * p = u        and        s2 * z + t2 * p = v
   * halving u and v (adjusting the coefficients mod p when they are odd)
   * and subtracting, until u = 0. Then v = gcd(z, p) = 1 and s2 is the
   * inverse:  s2 * z = 1 (mod p).
   *
   * Computes `out = z^{-1} mod p`.
   */
  private invert(z: number[], out: number[]): void {
    const n: number = NUM_LIMBS_255BIT;

    // u = z, v = p, s = 1, s2 = 0.  `pMod` holds the constant p = 2^255-19
    // (used for the "+p when odd" adjustment during halving).
    const u: number[] = new Array<number>(n);
    const v: number[] = new Array<number>(n);
    const s: number[] = new Array<number>(n);
    const s2: number[] = new Array<number>(n);
    const t: number[] = new Array<number>(n);
    const pMod: number[] = new Array<number>(n);

    for (let i = 0; i < n; i++) {
      u[i] = z[i];
      s[i] = 0;
      s2[i] = 0;
      // p = 2^255 - 19:
      //   limb 0     = (-19) mod 2^26 = 2^26 - 19 = 67108845
      //   limbs 1..8 = 0x3ffffff (26 bits each)
      //   limb 9     = bits 234..254 of (2^255 - 19) = 2^21 - 1 = 2097151
      pMod[i] = MASK26;
    }
    pMod[0] = 67108845; // 0x3FFFFED
    pMod[9] = 2097151;  // 0x1FFFFF
    s[0] = 1;
    for (let i = 0; i < n; i++) {
      v[i] = pMod[i];
    }

    // Binary extended Euclidean loop.
    let uNonZero: boolean = true;
    while (uNonZero) {
      // Check if u == 0.
      uNonZero = false;
      for (let i = 0; i < n; i++) {
        if (u[i] !== 0) {
          uNonZero = true;
          break;
        }
      }
      if (!uNonZero) {
        break;
      }

      // Halve u (u stays odd), adjusting s mod p when s is odd.
      while ((u[0] & 1) === 0) {
        this.shiftRight1(u);
        if ((s[0] & 1) !== 0) {
          // s = (s + p) / 2.  s < p and p < 2^255, so s + p < 2^256 which
          // fits in 10 limbs (260 bits); use the raw (non-reducing) add.
          this.addRaw(s, pMod, t);
          this.copy(t, s);
        }
        this.shiftRight1(s);
      }

      // Halve v (v stays odd), adjusting s2 mod p when s2 is odd.
      while ((v[0] & 1) === 0) {
        this.shiftRight1(v);
        if ((s2[0] & 1) !== 0) {
          // s2 = (s2 + p) / 2
          this.addRaw(s2, pMod, t);
          this.copy(t, s2);
        }
        this.shiftRight1(s2);
      }

      // Subtract the smaller from the larger.
      if (this.compareAbs(u, v) >= 0) {
        // u -= v ; s -= s2
        this.fieldSub(u, v, t);
        this.copy(t, u);
        this.fieldSub(s, s2, t);
        this.copy(t, s);
      } else {
        // v -= u ; s2 -= s
        this.fieldSub(v, u, t);
        this.copy(t, v);
        this.fieldSub(s2, s, t);
        this.copy(t, s2);
      }
    }

    // u == 0, v == gcd(z, p) == 1, and s2 * z = 1 (mod p).
    // s2 is already in [0, p) because fieldSub keeps limbs reduced, but
    // reduce once more for safety.
    this.copy(s2, out);
    this.fieldReduceInPlace(out);
  }

  /**
   * Compare two 10-limb values (both fully reduced, i.e. < p).
   * Returns -1, 0 or 1 according to a < b, a == b, a > b.
   */
  private compareAbs(a: number[], b: number[]): number {
    for (let i = NUM_LIMBS_255BIT - 1; i >= 0; i--) {
      if (a[i] > b[i]) {
        return 1;
      }
      if (a[i] < b[i]) {
        return -1;
      }
    }
    return 0;
  }

  /** Shift a 10-limb value right by 1 bit (26-bit limbs). */
  private shiftRight1(a: number[]): void {
    let carry: number = 0;
    for (let i = a.length - 1; i >= 0; i--) {
      // The LSB of limb i lands at bit 25 of limb i-1 (limbs are 26 bits wide).
      const bit: number = (a[i] & 1) << 25;
      a[i] = (a[i] >>> 1) | carry;
      carry = bit;
    }
  }

  /** Reduce a 10-limb value mod p in place.
   *
   *  Works for inputs up to 2^260 - 19 (i.e. limbs < 2^26). The carry out
   *  of the 255-bit window means the value was (x mod 2^255) + carry * 2^255;
   *  since 2^255 = p + 19, the carry is folded back in as carry * 19. The
   *  fold itself can carry, so it is looped; at most a couple of passes are
   *  needed. Finally one trial subtraction of p normalizes the result.
   */
  private fieldReduceInPlace(a: number[]): void {
    // Pass 1: propagate carries and capture the carry out of limb 9.
    let carry: number = 0;
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      const sum: number = a[i] + carry;
      const lo: number = sum & MASK26;
      carry = carryOf(sum, lo);
      a[i] = lo;
    }
    // Fold: carry * 2^255 = carry * (p + 19) = carry * 19 (mod p).
    while (carry !== 0) {
      let extra: number = carry * 19;
      carry = 0;
      for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
        const sum: number = a[i] + extra;
        const lo: number = sum & MASK26;
        extra = carryOf(sum, lo);
        a[i] = lo;
      }
      carry = extra;
    }
    // One trial subtraction of p = 2^255 - 19: add 19, subtract 2^255.
    let sum: number = 19;
    const t2: number[] = new Array<number>(NUM_LIMBS_255BIT);
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      sum += a[i];
      t2[i] = sum & MASK26;
      sum = carryOf(sum, t2[i]);
    }
    // sum is the borrow bit: 1 means t2 (the +19 version) wrapped past 2^255,
    // i.e. the original was >= p and t2 is the correct reduced value.
    const mask: number = -((sum >> 26) & 1);
    for (let i = 0; i < NUM_LIMBS_255BIT; i++) {
      a[i] = (a[i] & ~mask) | (t2[i] & mask);
    }
  }

  // ------------------------------------------------------------------
  // Misc
  // ------------------------------------------------------------------

  /** Copy src into dst. */
  private copy(src: number[], dst: number[]): void {
    for (let i = 0; i < src.length; i++) {
      dst[i] = src[i];
    }
  }
}