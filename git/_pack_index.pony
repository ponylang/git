use "collections"

primitive _Index
  fun limit(): USize => 8_388_608

  fun packs(): USize => 32

  fun check_size(size: USize): (None | InvalidData | Unsupported) =>
    if size < 32 then return InvalidData end
    if size >= 0x8000_0000 then return Unsupported end
    None

  fun apply(
    data: String,
    header: String,
    trailer: String,
    size: USize,
    name: String)
    : (_PackIndex | Unsupported | InvalidData)
  =>
    if (header.size() != 12) or (trailer.size() != 20) or
      (name != _Hex(trailer)) or (data.size() > limit())
    then
      return InvalidData
    end
    try
      let idx = _Cursor(data)
      let pack = _Cursor(header)
      if (idx.word()? != 0xff74_4f63) or (pack.take(4)? != "PACK") then
        return InvalidData
      end
      if (idx.word()? != 2) or (pack.word()? != 2) then return Unsupported end
      let count = pack.word()?
      // The fanout table ends with the total number of records.
      idx.pos = 1028
      if (idx.word()? != count) or (count > ((data.size() - 1032) / 28)) then
        return InvalidData
      end
      let offsets = 1032 + (24 * count)
      let end_pos = offsets + (4 * count)
      if (data.size() < (end_pos + 40)) or
        (data.trim(data.size() - 40, data.size() - 20) != trailer) or
        (_Sha1(data.trim(0, data.size() - 20))? != data.trim(data.size() - 20))
      then
        return InvalidData
      end
      idx.pos = offsets
      let order = Array[U64](count)
      for i in Range[USize].till(0, count) do
        let offset = idx.word()?
        if offset >= 0x8000_0000 then return Unsupported end
        order.push((offset.u64() << 32) or i.u64())
      end
      if data.size() != (end_pos + 40) then return InvalidData end
      _PackIndex(data, size -? 20, Sort[Array[U64], U64](order))?
    else
      InvalidData
    end

class _PackIndex
  """
  Find a record by ID or look up its length, ID and CRC by offset.
  """
  let _data: String
  let _end: USize
  // The high word holds the pack offset. The low word holds the ID row.
  let _order: Array[U64]

  new create(data: String, end_pos: USize, order: Array[U64]) ? =>
    _data = data
    _end = end_pos
    _order = order
    if _offset(0)? != 12 then error end
    let fanout = _Cursor(data)
    fanout.pos = 8
    var row: USize = 0
    for bucket in Range[USize].till(0, 256) do
      let stop = fanout.word()?
      if (stop < row) or (stop > order.size()) then error end
      while row < stop do
        let pos = _id(row)
        if data(pos)?.usize() != bucket then error end
        if (row > 0) and
          (data.compare_sub(data, 20, pos.isize() - 20, pos.isize()) isnt Less)
        then
          error
        end
        if _offset(row)? >= _offset(row + 1)? then error end
        row = row + 1
      end
    end
    if row != order.size() then error end

  fun _id(row: USize): USize => 1032 + (20 * row)

  fun _offset(i: USize): USize ? =>
    if i == _order.size() then _end else (_order(i)? >> 32).usize() end

  fun _lower_bound(id: String): USize =>
    var lo: USize = 0
    var hi = _order.size()
    while lo < hi do
      let row = lo + ((hi - lo) / 2)
      if _data.compare_sub(id, 20, _id(row).isize()) is Less then
        lo = row + 1
      else
        hi = row
      end
    end
    lo

  fun find(id: String): (USize | None) ? =>
    if id.size() != 20 then error end
    let row = _lower_bound(id)
    if (row == _order.size()) or
      (_data.compare_sub(id, 20, _id(row).isize()) isnt Equal)
    then
      return None
    end
    let cursor = _Cursor(_data)
    cursor.pos = _id(_order.size()) + (4 * (_order.size() + row))
    cursor.word()?

  fun matching_ids(found: _Matches) ? =>
    var row = _lower_bound(found.first)
    while row < _order.size() do
      if not found.add(_data.trim(_id(row), _id(row + 1)))? then break end
      row = row + 1
    end

  fun record(offset: USize): (USize, String, U32) ? =>
    var lo: USize = 0
    var hi = _order.size()
    while lo < hi do
      let i = lo + ((hi - lo) / 2)
      let pos = _offset(i)?
      if pos < offset then
        lo = i + 1
      elseif pos > offset then
        hi = i
      else
        let row = _order(i)?.u32().usize()
        let cursor = _Cursor(_data)
        cursor.pos = _id(_order.size()) + (4 * row)
        let id = _data.trim(_id(row), _id(row + 1))
        return (_offset(i + 1)? - pos, id, cursor.word()?.u32())
      end
    end
    error
