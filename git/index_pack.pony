use "collections"

class val PackIndex
  """
  A version 2 pack index and the shared basename for the pack and index.
  """
  let basename: String
    """The prefix pack- followed by the lowercase pack checksum."""
  let bytes: String
    """The complete binary .idx file."""

  new val _create(name: String, data: String) =>
    basename = name
    bytes = data

primitive IndexPack
  """
  Build a version 2 pack index for the exact input bytes. Store the pack
  as basename.pack and the index bytes as basename.idx. Rebuild the index
  if the pack changes. This index locates packed objects. It does not
  represent staged files.
  """
  fun apply(pack: String): (PackIndex | InvalidData) =>
    """
    Decode a self-contained version 2 SHA-1 pack with unique object IDs.
    See the Limits section of the README for the pack limits.
    Check the pack checksum and resolve all deltas. Return InvalidData for
    a malformed, unsupported or oversized pack. Do not check the contents
    of commits, tags or trees or require every referenced object.
    """
    try _Pack.index(pack)? else InvalidData end

class val _IndexRow is Comparable[_IndexRow]
  let id: String
  let offset: USize
  let crc: U32

  new val create(raw: String, pos: USize, check: U32) =>
    id = raw
    offset = pos
    crc = check

  fun eq(that: _IndexRow box): Bool => id == that.id
  fun lt(that: _IndexRow box): Bool => id < that.id

primitive _WritePackIndex
  fun apply(pack: String, offsets: Map[USize, _Object] box): PackIndex ? =>
    // A forward delta can resolve after its successor. Only the original
    // record order gives the boundaries for CRCs.
    let count = offsets.size()
    let order = Array[USize](count)
    for pos in offsets.keys() do order.push(pos) end
    Sort[Array[USize], USize](order)
    let crc = _Crc32
    let end_pos = pack.size() - 20
    let rows = recover iso Array[_IndexRow](count) end
    for (i, start) in order.pairs() do
      let stop = if (i + 1) == count then end_pos else order(i + 1)? end
      let check = crc(pack.trim(start, stop))?
      rows.push(_IndexRow(offsets(start)?.id, start, check))
    end
    let records: Array[_IndexRow] val =
      recover val Sort[Array[_IndexRow], _IndexRow](consume rows) end
    let trailer = pack.trim(end_pos)
    let bytes: String = recover val _encode(records, trailer)? end
    PackIndex._create("pack-" + _Hex(trailer), bytes)

  fun _encode(rows: Array[_IndexRow] val, trailer: String): String ref ? =>
    // The 64 MiB pack limit keeps every offset in the ordinary table.
    let out = String(1072 + (28 * rows.size()))
    out .> push(255) .> append("tOc")
    _word(out, 2)
    var n: USize = 0
    for bucket in Range[USize].till(0, 256) do
      while (n < rows.size()) and (rows(n)?.id(0)?.usize() == bucket) do
        n = n + 1
      end
      _word(out, n)
    end
    for row in rows.values() do out.append(row.id) end
    for row in rows.values() do _word(out, row.crc.usize()) end
    for row in rows.values() do _word(out, row.offset) end
    out.append(trailer)
    out.append(_Sha1(out)?)
    out

  fun _word(out: String ref, n: USize) =>
    out .> push((n >> 24).u8()) .> push((n >> 16).u8())
      .> push((n >> 8).u8()) .> push(n.u8())
