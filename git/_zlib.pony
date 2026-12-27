use "collections"

primitive _Zlib
  fun _adler(data: String box): U32 =>
    var a: U32 = 1
    var b: U32 = 0
    for byte in data.values() do
      a = (a + byte.u32()) % 65521
      b = (b + a) % 65521
    end
    (b << 16) or a

  fun store(data: String): String =>
    recover val
      let out: String ref = String
      append(out, data)
      out
    end

  fun append(out: String ref, data: String) =>
    _header(out)
    _stored(out, data)
    _trailer(out, data)

  fun _header(out: String ref) =>
    out.push(0x78)
    out.push(1)

  fun _stored(out: String ref, data: String) =>
    var pos: USize = 0
    repeat
      let len = (data.size() - pos).min(65535)
      out.push(if (pos + len) == data.size() then 1 else 0 end)
      out.push(len.u8())
      out.push((len >> 8).u8())
      out.push(not len.u8())
      out.push(not (len >> 8).u8())
      out.append(data, pos, len)
      pos = pos + len
    until pos == data.size() end

  fun _trailer(out: String ref, data: String) =>
    let sum = _adler(data)
    out.push((sum >> 24).u8())
    out.push((sum >> 16).u8())
    out.push((sum >> 8).u8())
    out.push(sum.u8())

class _Inflate
  """
  RFC 1950 streams without a preset dictionary. The second result points to
  the byte after the checksum, even when the input contains more streams.
  """
  embed _fixed: _Huffman = _Huffman
  embed _offsets: _Huffman = _Huffman
  embed _lit: _Huffman = _Huffman
  embed _dist: _Huffman = _Huffman
  embed _table: _Huffman = _Huffman
  embed _lengths: Array[USize] = Array[USize](320)
  var _ready: Bool = false
  var _blocks: USize

  new create(blocks: USize = 200_000) => _blocks = blocks

  fun remaining(): USize => _blocks

  fun ref inflate(
    data: String,
    start: USize,
    limit: USize,
    exact: Bool = false)
    : (String, USize) ?
  =>
    let cmf = data(start)?.usize()
    let flg = data(start + 1)?.usize()
    if ((cmf and 15) != 8) or (cmf >= 128) or ((flg and 32) != 0) or
      ((((cmf << 8) + flg) % 31) != 0)
    then
      error
    end
    let bits = _Bits(data, start + 2)
    let window: USize = 256 << (cmf >> 4)
    var out: String iso = recover iso String(if exact then limit else 0 end) end
    var last: USize = 0
    repeat
      _blocks = _blocks -? 1
      last = bits.read(1)?
      match bits.read(2)?
      | 0 =>
        bits.align()
        let n = bits.read(16)?
        if ((n xor bits.read(16)?) != 65535) or (n > (limit - out.size())) or
          (n > (data.size() - bits.pos))
        then
          error
        end
        out.append(data, bits.pos, n)
        bits.pos = bits.pos + n
      | 1 =>
        if not _ready then
          let lengths = Array[USize].init(8, 288)
          for i in Range[USize].till(144, 256) do lengths(i)? = 9 end
          for i in Range[USize].till(256, 280) do lengths(i)? = 7 end
          _fixed.build(lengths)?
          _offsets.build(Array[USize].init(5, 32))?
          _ready = true
        end
        out = _codes(bits, consume out, limit, window, _fixed, _offsets)?
      | 2 =>
        _dynamic(bits)?
        out = _codes(bits, consume out, limit, window, _lit, _dist)?
      else error
      end
    until last == 1 end
    bits.align()
    var check: U32 = 0
    for i in Range[USize].till(0, 4) do
      check = (check << 8) or bits.read(8)?.u32()
    end
    let body: String = consume out
    if exact and (body.size() != limit) then error end
    if check != _Zlib._adler(body) then error end
    (body, bits.pos)

  fun ref _dynamic(bits: _Bits) ? =>
    let n = bits.read(5)? + 257
    let m = bits.read(5)? + 1
    if (n > 286) or (m > 30) then error end
    let order =
      [ as USize: 16; 17; 18; 0; 8; 7; 9; 6; 10; 5; 11; 4; 12
        3; 13; 2; 14; 1; 15]
    let codes = Array[USize].init(0, 19)
    for i in Range[USize].till(0, bits.read(4)? + 4) do
      codes(order(i)?)? = bits.read(3)?
    end
    _table.build(codes where complete = true)?
    let lens = _lengths .> clear()
    while lens.size() < (n + m) do
      let symbol = _table.read(bits)?
      (let count, let value: USize) =
        match symbol
        | 16 => (bits.read(2)? + 3, lens(lens.size() - 1)?)
        | 17 => (bits.read(3)? + 3, USize(0))
        | 18 => (bits.read(7)? + 11, USize(0))
        else (USize(1), symbol)
        end
      if (lens.size() + count) > (n + m) then error end
      for i in Range[USize].till(0, count) do lens.push(value) end
    end
    if lens(256)? == 0 then error end
    _lit.build(lens where size = n)?
    _dist.build(lens, true where start = n)?

  fun _codes(
    bits: _Bits,
    out: String iso,
    limit: USize,
    window: USize,
    lit: _Huffman box,
    dist: _Huffman box)
    : String iso^ ?
  =>
    while true do
      let code = lit.read(bits)?
      if code < 256 then
        if out.size() >= limit then error end
        out.push(code.u8())
      elseif code == 256 then
        return consume out
      else
        if code > 285 then error end
        let len =
          if code == 285 then USize(258)
          else 3 + _extra(bits, code - 257, 2)?
          end
        let d = dist.read(bits)?
        if d > 29 then error end
        let back = 1 + _extra(bits, d, 1)?
        if (back > window) or (back > out.size()) or
          (len > (limit - out.size()))
        then
          error
        end
        // Overlapping matches can read bytes produced by the same match.
        for i in Range[USize].till(0, len) do
          out.push(out(out.size() - back)?)
        end
      end
    end
    error

  fun _extra(bits: _Bits, index: USize, shift: USize): USize ? =>
    // RFC 1951 section 3.2.5 doubles the interval after each group of codes.
    let group = index >> shift
    if group < 2 then return index end
    let width: USize = 1 << shift
    ((width + (index % width)) << (group - 1)) + bits.read(group - 1)?

class _Bits
  let _data: String
  var pos: USize
  var _value: USize = 0
  var _left: USize = 0

  new create(data: String, start: USize) =>
    _data = data
    pos = start

  fun ref align() =>
    _left = 0
    _value = 0

  fun ref read(n: USize): USize ? =>
    while _left < n do
      _value = _value or (_data(pos)?.usize() << _left)
      pos = pos + 1
      _left = _left + 8
    end
    let result = _value and ((USize(1) << n) - 1)
    _value = _value >> n
    _left = _left - n
    result

class _Huffman
  embed _count: Array[USize] = Array[USize].init(0, 16)
  embed _symbols: Array[USize] = Array[USize]

  fun ref build(
    lengths: Array[USize] box,
    empty: Bool = false,
    complete: Bool = false,
    start: USize = 0,
    size: USize = USize.max_value())
    ?
  =>
    let stop = lengths.size().min(start +? size.min(lengths.size()))
    _symbols.clear()
    for i in Range[USize].till(0, 16) do _count(i)? = 0 end
    for i in Range[USize].till(start, stop) do
      let n = lengths(i)?
      _count(n)? = _count(n)? + 1
    end
    let used = (stop - start) - _count(0)?
    if empty and (used == 0) then return end
    var free: USize = 1
    for n in Range[USize].through(1, 15) do
      free = (free * 2) -? _count(n)?
      for i in Range[USize].till(start, stop) do
        if lengths(i)? == n then _symbols.push(i - start) end
      end
    end
    if (free > 0) and (complete or (used != 1) or (_count(1)? != 1)) then
      error
    end

  fun read(bits: _Bits): USize ? =>
    var index: USize = 0
    var code: USize = 0
    for n in Range[USize].through(1, 15) do
      code = (code << 1) or bits.read(1)?
      let count = _count(n)?
      if code < count then return _symbols(index + code)? end
      code = code - count
      index = index + count
    end
    error
