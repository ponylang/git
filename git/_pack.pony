use "collections"

type _Objects is Map[String, _Object] val

class val _Object
  let kind: U8
  let body: String
  let id: String
  // Depth applies only to delta resolution in the original pack.
  // A private refresh can write the same object as a full record.
  let depth: USize

  new val create(k: U8, data: String, level: USize = 0) ? =>
    kind = k
    body = data
    depth = level
    id = _Sha1(data, _ObjectHeader(k, data.size())?)?

  new val from_git_object(obj: GitObject) ? =>
    id = obj.id._raw()?
    kind = _KindCode(obj.kind)
    body = obj.body
    depth = 0

  fun matches(that: _Object): Bool =>
    (kind == that.kind) and (body == that.body)

primitive _ObjectHeader
  fun apply(k: U8, size: USize): String ? =>
    name(k)? + " " + size.string() + "\x00"

  fun name(k: U8): String ? =>
    match k
    | 1 => "commit"
    | 2 => "tree"
    | 3 => "blob"
    | 4 => "tag"
    else error
    end

class _Cursor
  let data: String
  var pos: USize = 0

  new create(bytes: String) => data = bytes

  fun ref byte(): USize ? =>
    let b = data(pos)?
    pos = pos + 1
    b.usize()

  fun ref take(n: USize): String ? =>
    if n > (data.size() - pos) then error end
    let s = data.trim(pos, pos + n)
    pos = pos + n
    s

  fun ref word(): USize ? =>
    var v: USize = 0
    for i in Range[USize].till(0, 4) do v = (v << 8) or byte()? end
    v

  fun ref size(first: USize, width: USize = 7): USize ? =>
    var value = first and ((USize(1) << width) - 1)
    var shift = width
    var b = first
    while b >= 128 do
      b = byte()?
      if (shift >= 32) or ((b and 127) > (USize(0xffff_ffff) >> shift)) then
        error
      end
      value = value or ((b and 127) << shift)
      shift = shift + 7
    end
    value

  fun ref ofs_number(): USize ? =>
    var b = byte()?
    var n = b and 127
    while b >= 128 do
      b = byte()?
      n = ((n +? 1) *? 128) +? (b and 127)
    end
    n

  fun ref distance(): USize ? =>
    let n = ofs_number()?
    if n == 0 then error end
    n

primitive _Delta
  fun max_depth(): USize => 64

  fun apply(base: _Object, code: String, limit: USize): _Object ? =>
    // Git requires at least four bytes even when the result is empty.
    if code.size() < 4 then error end
    let input = _Cursor(code)
    if input.size(input.byte()?)? != base.body.size() then error end
    let size = input.size(input.byte()?)?
    if (size > limit) or (base.depth >= max_depth()) then error end
    let out = recover iso String(size) end
    var left = size
    while input.pos < code.size() do
      let op = input.byte()?
      if op >= 128 then
        let start = _field(input, op, 4)?
        let count = _field(input, op >> 4, 3)?
        let n = if count == 0 then USize(65536) else count end
        if (start > base.body.size()) or (n > (base.body.size() - start)) then
          error
        end
        left = left -? n
        out.append(base.body, start, n)
      else
        if op == 0 then error end
        left = left -? op
        out.append(input.take(op)?)
      end
    end
    if left != 0 then error end
    _Object(base.kind, consume out, base.depth + 1)?

  fun _field(input: _Cursor, mask: USize, n: USize): USize ? =>
    var result: USize = 0
    for i in Range[USize].till(0, n) do
      if ((mask >> i) and 1) == 1 then
        result = result or (input.byte()? << (8 * i))
      end
    end
    result

class val _Pending
  let offset: USize
  let base: (USize | String)
  let code: String

  new val create(pos: USize, key: (USize | String), data: String) =>
    offset = pos
    base = key
    code = data

primitive _ObjectLimits
  fun decoded(): USize => 134_217_728

  fun encoded(): USize => 67_108_864

  fun objects(): USize => 100_000

  fun blocks(): USize => 200_000

class _Budget
  embed streams: _Inflate
  var encoded: USize
  var decoded: USize
  var objects: USize

  new create(
    bytes: USize = _ObjectLimits.decoded(),
    compressed: USize = _ObjectLimits.encoded(),
    count: USize = _ObjectLimits.objects(),
    blocks: USize = _ObjectLimits.blocks())
  =>
    streams = _Inflate(blocks)
    encoded = compressed
    decoded = bytes
    objects = count

  fun ref reserve(n: USize, count: USize) ? =>
    encoded = encoded -? n
    objects = objects -? count

primitive _PackEntry
  // For an indexed read the cursor starts at zero, but an OFS delta
  // measures the distance from the record's absolute pack offset.
  fun apply(input: _Cursor, pos: USize, budget: _Budget)
    : (_Object | _Pending) ?
  =>
    let first = input.byte()?
    let size = input.size(first, 4)?
    let kind = (first >> 4) and 7
    if (size > budget.decoded) or (kind == 0) or (kind == 5) then error end
    let key: (USize | String) =
      match kind
      | 6 => pos -? input.distance()?
      | 7 => input.take(20)?
      else USize(0)
      end
    (let body, let stop) =
      budget.streams.inflate(input.data, input.pos, size where exact = true)?
    input.pos = stop
    budget.decoded = budget.decoded - size
    if kind < 5 then _Object(kind.u8(), body)? else _Pending(pos, key, body) end

  fun expand(base: _Object, delta: _Pending, budget: _Budget): _Object ? =>
    let obj = _Delta(base, delta.code, budget.decoded)?
    budget.decoded = budget.decoded - obj.body.size()
    obj

class _Pack
  """
  A pack must supply all its own bases. REF_DELTA can name an object that
  comes later.
  """
  embed _offsets: Map[USize, _Object] = Map[USize, _Object]
  let _objects: Map[String, _Object] = Map[String, _Object]
  let _budget: _Budget

  new create(budget: _Budget = _Budget) => _budget = budget

  fun ref index(data: String): PackIndex ? =>
    read(data)?
    _WritePackIndex(data, _offsets)?

  fun ref read(data: String): Map[String, _Object] ? =>
    if data.size() < 32 then error end
    _budget.reserve(data.size(), 0)?
    let end_pos = data.size() - 20
    let input = _Cursor(data.trim(0, end_pos))
    if (input.take(4)? != "PACK") or (input.word()? != 2) or
      (_Sha1(input.data)? != data.trim(end_pos))
    then
      error
    end
    let count = input.word()?
    _budget.reserve(0, count)?
    let pending: Array[_Pending] = Array[_Pending]
    for i in Range[USize].till(0, count) do
      let pos = input.pos
      match \exhaustive\ _PackEntry(input, pos, _budget)?
      | let obj: _Object => _add(pos, obj)?
      | let delta: _Pending => pending.push(delta)
      end
    end
    if input.pos != end_pos then error end
    while pending.size() > 0 do
      var kept: USize = 0
      for entry in pending.values() do
        let base =
          try
            match \exhaustive\ entry.base
            | let id: String => _objects(id)?
            | let pos: USize => _offsets(pos)?
            end
          else
            pending(kept)? = entry
            kept = kept + 1
            continue
          end
        _add(entry.offset, _PackEntry.expand(base, entry, _budget)?)?
      end
      if kept == pending.size() then error end
      pending.truncate(kept)
    end
    _objects

  fun ref _add(pos: USize, obj: _Object) ? =>
    if _objects.contains(obj.id) then error end
    _objects(obj.id) = obj
    _offsets(pos) = obj

primitive _WritePack
  fun apply(objects: Array[_Object] val): String ? =>
    recover val _write(objects)? end

  fun _write(objects: Array[_Object] val): String ref ? =>
    let out = header(objects.size())
    let encoder: _Deflate = _Deflate
    for obj in objects.values() do append(out, encoder, obj)? end
    out.append(_Sha1(out)?)
    out

  fun header(count: USize, capacity: USize = 12): String ref^ =>
    let out: String ref = String(capacity) .> append("PACK\x00\x00\x00\x02")
    out.push((count >> 24).u8())
    out.push((count >> 16).u8())
    out.push((count >> 8).u8())
    out.push(count.u8())
    consume out

  fun append(
    out: String ref,
    encoder: _Deflate,
    obj: _Object,
    max_end: USize = -1)
    : USize ?
  =>
    record(out, encoder, obj.kind, obj.body, max_end)?

  fun record(
    out: String ref,
    encoder: _Deflate,
    kind: U8,
    body: String,
    max_end: USize)
    : USize ?
  =>
    var n = body.size()
    var b = (kind << 4) or (n.u8() and 15)
    n = n >> 4
    while n > 0 do
      out.push(b or 128)
      b = n.u8() and 127
      n = n >> 7
    end
    out.push(b)
    encoder.append(out, body, max_end)?
