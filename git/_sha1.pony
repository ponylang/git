use "collections"

primitive _Sha1
  """
  RFC 3174. The result contains the 20 digest bytes.
  """
  fun apply(data: String box, prefix: String = ""): String ? =>
    // Only the first block can contain bytes from the Git object header.
    if prefix.size() > 64 then error end
    let total = prefix.size() +? data.size()
    let first: String ref = String(64)
    if prefix.size() > 0 then
      first.append(prefix)
      first.append(data, 0, 64 - prefix.size())
    end
    let words = Array[U32].init(0, 80)
    var h0: U32 = 0x67452301
    var h1: U32 = 0xefcdab89
    var h2: U32 = 0x98badcfe
    var h3: U32 = 0x10325476
    var h4: U32 = 0xc3d2e1f0
    let end_pos = total - (total % 64)
    let tail: String ref = String(128)
    if end_pos == 0 then tail.append(prefix) end
    tail.append(data, end_pos - end_pos.min(prefix.size()))
    tail.push(0x80)
    while (tail.size() % 64) != 56 do tail.push(0) end
    for i in Range[USize].till(0, 8) do
      tail.push(((total.u64() * 8) >> ((7 - i.u64()) * 8)).u8())
    end
    for pos in Range[USize].till(0, end_pos + tail.size(), 64) do
      (let src, let start) =
        if pos >= end_pos then (tail, pos - end_pos)
        elseif pos < prefix.size() then (first, USize(0))
        else (data, pos - prefix.size())
        end
      for i in Range[USize].till(0, 16) do
        let j = start + (4 * i)
        words(i)? = (src(j)?.u32() << 24) or (src(j + 1)?.u32() << 16) or
          (src(j + 2)?.u32() << 8) or src(j + 3)?.u32()
      end
      for i in Range[USize].till(16, 80) do
        words(i)? = (words(i - 3)? xor words(i - 8)? xor words(i - 14)? xor
          words(i - 16)?).rotl(1)
      end
      var a = h0
      var b = h1
      var c = h2
      var d = h3
      var e = h4
      for i in Range[USize].till(0, 80) do
        (let f: U32, let k: U32) =
          if i < 20 then ((b and c) or ((not b) and d), 0x5a827999)
          elseif i < 40 then (b xor c xor d, 0x6ed9eba1)
          elseif i < 60 then ((b and c) or (b and d) or (c and d), 0x8f1bbcdc)
          else (b xor c xor d, 0xca62c1d6)
          end
        let next = a.rotl(5) + f + e + k + words(i)?
        e = d
        d = c
        c = b.rotl(30)
        b = a
        a = next
      end
      h0 = h0 + a
      h1 = h1 + b
      h2 = h2 + c
      h3 = h3 + d
      h4 = h4 + e
    end
    let digest = recover iso String(20) end
    for w in [h0; h1; h2; h3; h4].values() do
      digest.push((w >> 24).u8())
      digest.push((w >> 16).u8())
      digest.push((w >> 8).u8())
      digest.push(w.u8())
    end
    consume digest
