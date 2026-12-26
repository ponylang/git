use "collections"

class _Deflate
  // Reuse the allocation across independent zlib streams. A single
  // candidate per hash bounds the search even on highly repetitive input.
  embed _positions: Array[USize] = Array[USize]

  fun ref append(out: String ref, data: String, max_end: USize = -1): USize ? =>
    // Return the number of DEFLATE blocks in this stream.
    let size = data.size()
    let room = max_end -? out.size()
    if size < 64 then
      if (size + 11) > room then error end
      _Zlib.append(out, data)
      return 1
    end
    if room < 6 then error end
    _Zlib._header(out)
    let start = out.size()
    var blocks = 1 + ((size - 1) / 65535)
    let limit = (start +? size) +? (5 * blocks)
    // Leave four bytes for Adler-32. The fixed encoder uses an
    // exclusive upper bound because a tie goes to stored blocks.
    if _fixed(out, data, limit.min(max_end - 3))? then
      blocks = 1
    else
      if limit > (max_end - 4) then error end
      out.truncate(start)
      _Zlib._stored(out, data)
    end
    _Zlib._trailer(out, data)
    blocks

  fun ref _fixed(out: String ref, data: String, limit: USize): Bool ? =>
    let size = data.size()
    let slots = size.min(16384).next_pow2()
    let shift = slots.u32().clz() + 1
    _positions .> clear() .> reserve(slots)
    for i in Range[USize].till(0, slots) do _positions.push(size) end

    let bits = _DeflateBits(out)
    let start = out.size()
    // Stopping early can save CPU time on incompressible data. It can
    // also skip a repetitive suffix that would compress well.
    var probe = if size > 65535 then USize(32768) else size end
    bits.write(3, 3)
    var pos: USize = 0
    while pos < size do
      if out.size() >= limit then return false end
      if pos >= probe then
        if (out.size() - start) > (pos + (pos >> 5)) then return false end
        probe = size
      end
      if (size - pos) >= 4 then
        let key = _hash(data, pos, shift)?
        let prev = _positions.update(key, pos)?
        if (prev < pos) and ((pos - prev) <= 32768) then
          let max_len = (size - pos).min(258)
          var len: USize = 0
          while (len < max_len) and (data(prev + len)? == data(pos + len)?) do
            len = len + 1
          end
          // Four literals always cost more than this match, even at the
          // maximum distance. A three-byte match can cost more than literals.
          if len >= 4 then
            bits.pair(len, pos - prev)
            pos = pos + len
            continue
          end
        end
      end
      bits.symbol(data(pos)?.usize())
      pos = pos + 1
    end
    bits.finish()
    out.size() < limit

  fun _hash(data: String, pos: USize, shift: U32): USize ? =>
    let word = data(pos)?.u32() or (data(pos + 1)?.u32() << 8) or
      (data(pos + 2)?.u32() << 16) or (data(pos + 3)?.u32() << 24)
    ((word * 2654435761) >> shift).usize()

class _DeflateBits
  let _out: String ref
  var _pending: USize = 0
  var _count: USize = 0

  new create(out: String ref) => _out = out

  fun ref write(value: USize, width: USize) =>
    _pending = _pending or (value << _count)
    _count = _count + width
    while _count >= 8 do
      _out.push(_pending.u8())
      _pending = _pending >> 8
      _count = _count - 8
    end

  fun ref _code(value: USize, width: USize) =>
    // Only Huffman codes start with the most significant bit.
    write(value.bit_reverse() >> (value.bitwidth() - width), width)

  fun ref symbol(n: USize) =>
    // Fixed literal and length ranges from RFC 1951 section 3.2.6.
    if n < 144 then _code(48 + n, 8)
    elseif n < 256 then _code(256 + n, 9)
    elseif n < 280 then _code(n - 256, 7)
    else _code(n - 88, 8)
    end

  fun ref pair(length: USize, distance: USize) =>
    if length == 258 then symbol(285)
    else _interval(length - 3 where length = true)
    end
    _interval(distance - 1 where length = false)

  fun ref _interval(value: USize, length: Bool) =>
    // Invert the groups in RFC 1951 section 3.2.5. Each additional
    // bit doubles the span of four length codes or two distance codes.
    let shift: USize = if length then 2 else 1 end
    let extra =
      if value < (USize(2) << shift) then USize(0)
      else (value.bitwidth() - value.clz()) - (shift + 1)
      end
    let index = (extra << shift) + (value >> extra)
    if length then symbol(257 + index) else _code(index, 5) end
    if extra > 0 then write(value and ((USize(1) << extra) - 1), extra) end

  fun ref finish() =>
    symbol(256)
    if _count > 0 then _out.push(_pending.u8()) end
