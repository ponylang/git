use "collections"
use "pony_test"

primitive \nodoc\ _Encoded
  fun apply(src: String): String ? =>
    recover val
      let out: String ref = String
      _Deflate.append(out, src)?
      out
    end

  fun check(h: TestHelper, src: String): String ? =>
    let member = apply(src)?
    (let decoded, let stop) = _Inflate.inflate(member, 0, src.size())?
    h.assert_true(src == decoded, "round trip, bytes " + src.size().string())
    h.assert_eq[USize](member.size(), stop)
    let stored = _Zlib.store(src)
    h.assert_true(member.size() <= stored.size())
    if member.size() == stored.size() then
      h.assert_true(stored == member, "stored, bytes " + src.size().string())
    end
    member

  fun joined(h: TestHelper, inputs: Array[String] val) ? =>
    let prefix = "prefix\x00"
    let bytes: String =
      recover val
        let out: String ref = String .> append(prefix)
        let encoder: _Deflate = _Deflate
        for data in inputs.values() do encoder.append(out, data)? end
        out
      end
    h.assert_true(bytes.at(prefix))
    var pos = prefix.size()
    for input in inputs.values() do
      let fresh = check(h, input)?
      (let decoded, let stop) = _Inflate.inflate(bytes, pos, input.size())?
      h.assert_true(input == decoded, "decode at offset " + pos.string())
      h.assert_eq[USize](pos + fresh.size(), stop)
      h.assert_true(
        fresh == bytes.trim(pos, stop),
        "encoder reuse at offset " + pos.string())
      pos = stop
    end
    h.assert_eq[USize](bytes.size(), pos)

  fun records(high: USize, fourth: USize = 0): String =>
    // No four-byte sequence repeats. High literals cost one extra bit.
    let out = recover iso String end
    for i in Range[USize].till(0, 16384) do
      out
        .> push((i % 128).u8())
        .> push((i / 128).u8())
        .> push(if i < high then 144 else 143 end)
        .> push(if i < fourth then 144 else 142 end)
    end
    consume out

class \nodoc\ iso _TestDeflateChoice is UnitTest
  fun name(): String => "deflate/selection"

  fun apply(h: TestHelper) ? =>
    for size in [as USize: 0; 1; 63; 64; 65].values() do
      let src: String = "x" * size
      let member = _Encoded.check(h, src)?
      if size < 64 then
        h.assert_true(_Zlib.store(src) == member, size.string() + " bytes")
      else
        h.assert_true(member.size() < _Zlib.store(src).size())
      end
    end
    // These literal-only blocks take 68, 69, 69 and 70 bytes including
    // the end symbol and padding. Stored takes 69 bytes.
    for high in [as USize: 22; 23; 30; 31].values() do
      let src: String =
        recover val
          let data = String
          for i in Range[USize].till(0, 64 - high) do data.push(i.u8()) end
          for i in Range[USize].till(0, high) do data.push(144 + i.u8()) end
          data
        end
      _Encoded.joined(h, recover val [src; "following"] end)?
      if high == 22 then
        h.assert_eq[USize](74, _Encoded(src)?.size())
      else
        h.assert_true(
          _Zlib.store(src) == _Encoded(src)?,
          high.string() + " high literals")
      end
    end
    let unique = _Encoded.records(30)
    let cut = unique.trim(0, 65535)
    h.assert_true(
      _Zlib.store(cut) == _Encoded.check(h, cut)?,
      "tie at 65535 bytes")
    h.assert_eq[USize](65536 + 11, _Encoded.check(h, unique)?.size())
    let fallback = _Encoded.records(16384)
    h.assert_true(
      _Zlib.store(fallback) == _Encoded.check(h, fallback)?,
      "stored blocks at 65536 bytes")
    // At one window, the 3 header bits and four extra high literals
    // leave seven bits pending. The fifth adds one whole output byte.
    for extra in [as USize: 4; 5].values() do
      let prefix = _Encoded.records(8192, extra).trim(0, 32768)
      let mixed: String = prefix + ("\x00" * 32768)
      let shorter = mixed.trim(0, 65535)
      h.assert_true(_Encoded.check(h, shorter)?.size() < shorter.size())
      let encoded = _Encoded.check(h, mixed)?
      if extra == 4 then
        h.assert_true(encoded.size() < mixed.size())
      else
        h.assert_eq[USize](_Zlib.store(mixed).size(), encoded.size())
      end
    end
    let large: String = "abcdefgh" * 8192
    let small: String = "abcdefgh" * 8
    let ramp: String =
      recover val
        let s = String
        for i in Range[U8].till(0, 15) do s.push(i) end
        s.append("\x00" * 17)
        s
      end
    for (src, expected) in
      [(large, USize(1)); (fallback, USize(2)); ("", USize(1))].values()
    do
      let buffer = String
      h.assert_eq[USize](expected, _Deflate.append(buffer, src)?)
      let size = buffer.size()
      let exact = String .> push(0)
      _Deflate.append(exact, src, size + 1)?
      h.assert_eq[USize](size + 1, exact.size())
      for limit in [as USize: 0; 2; USize(16).min(size); size].values() do
        let cut_off = String .> push(0)
        try
          _Deflate.append(cut_off, src, limit)?
          h.fail("Exceeded output budget")
        else
          h.assert_true(cut_off.size() <= (limit + 6))
        end
      end
    end
    let inputs: Array[String] val =
      [large; fallback; small; large; ramp + ramp; ""]
    _Encoded.joined(h, inputs)?

class \nodoc\ iso _TestDeflateMatches is UnitTest
  fun name(): String => "deflate/matches"

  fun apply(h: TestHelper) ? =>
    // A round trip cannot distinguish code 285 from code 284 with all
    // five extra bits set.
    let full: String = "A" * 259
    h.assert_true(
      _Hex.decode("7801731c050067f841c4")? == _Encoded.check(h, full)?,
      "length 258 with code 285")
    let tail: String = "B" * 64
    let four = _Encoded("AAAAA" + tail)?
    h.assert_true(four.size() < _Encoded("ABCDE" + tail)?.size())
    for n in Range[USize].through(4, 258) do
      let data: String = ("A" * (n + 1)) + tail
      let member = _Encoded.check(h, data)?
      h.assert_eq[U8](3, member(2)? and 7)
    end

    for distance in
      [ as USize: 1; 2; 3; 4; 5; 6; 7; 8; 9; 12; 13; 16; 17; 24; 25; 32
        33; 48; 49; 64; 65; 96; 97; 128; 129; 192; 193; 256; 257; 384; 385
        512; 513; 768; 769; 1024; 1025; 1536; 1537; 2048; 2049; 3072
        3073; 4096; 4097; 6144; 6145; 8192; 8193; 12288; 12289; 16384
        16385; 24576; 24577; 32767; 32768
      ].values()
    do
      let member = _Encoded.check(h, _window(distance)?)?
      h.assert_eq[U8](3, member(2)? and 7)
    end
    let inside = _Encoded(_window(32768)?)?
    let outside = _Encoded.check(h, _window(32769)?)?
    h.assert_true(inside.size() < outside.size())

  fun _window(distance: USize): String ? =>
    let out = recover iso String end
    for i in Range[USize].till(0, distance) do
      out.push(if i < 64 then (i + 1).u8() else 0 end)
    end
    for i in Range[USize].till(0, 128) do out.push(out(i)?) end
    consume out

class \nodoc\ iso _TestDeflateRoundtrip is UnitTest
  fun name(): String => "deflate/roundtrip"

  fun apply(h: TestHelper) ? =>
    var state: U32 = 12345
    for n in
      [ as USize: 0; 1; 63; 64; 65; 127; 128; 129; 255; 1024; 8193
        65534; 65535; 65536; 131071
      ].values()
    do
      let bytes = recover iso String(n) end
      for i in Range[USize].till(0, n) do
        state = (state * 1664525) + 1013904223
        bytes.push((state >> 24).u8())
      end
      let data: String = consume bytes
      _Encoded.check(h, data)?
      for period in [as USize: 1; 3; 7; 31; 253].values() do
        let motif = data.trim(0, period)
        let src: String = motif.repeat_str((n / period) + 1)
        _Encoded.check(h, src.trim(0, n))?
      end
    end
