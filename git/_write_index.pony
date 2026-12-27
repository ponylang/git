class _WriteIndex
  let _data: String ref =
    String .> append("DIRC\x00\x00\x00\x02\x00\x00\x00\x00")
  let _limit: USize
  var _count: USize = 0

  new create(limit: USize = _StagingIndex.limit()) => _limit = limit

  fun ref apply(store: (_Objects | _IndexedStore), root: String)
    : (String ref | GitError)
  =>
    if _limit < 32 then return InvalidData end
    let leaves = _TreeLeaves
    try
      leaves(store, root, this)?
      _finish()?
    else
      leaves.failure
    end

  fun ref from_rows(rows: Array[_PathRow] val): String ref ? =>
    if _limit < 32 then error end
    for (i, row) in rows.pairs() do
      let leaf = row.leaf
      if _SortedLeaves.descendant(rows, i + 1, leaf.path)? isnt None then
        error
      end
      _leaf(leaf.path, leaf.entry)?
    end
    _finish()?

  fun ref _finish(): String ref ? =>
    _data(8)? = (_count >> 24).u8()
    _data(9)? = (_count >> 16).u8()
    _data(10)? = (_count >> 8).u8()
    _data(11)? = _count.u8()
    _data.append(_Sha1(_data)?)
    _data

  fun ref _leaf(path: String, item: Entry) ? =>
    let size = 62 + path.size()
    let padding = 8 - (size % 8)
    if (_data.size() + size + padding + 20) > _limit then error end
    if item.id.hex == _Names.zero() then error end
    // No working tree supplied the timestamps or other stat fields.
    _zeros(26)
    let mode: USize =
      match item.mode
      | "100644" => 0x81a4
      | "100755" => 0x81ed
      | "120000" => 0xa000
      | "160000" => 0xe000
      else error
      end
    _short(mode)
    _zeros(12)
    _Hex.decode_into(item.id.hex, _data)?
    _short(path.size().min(0xfff))
    _data.append(path)
    _zeros(padding)
    _count = _count + 1

  fun ref _short(n: USize) =>
    _data .> push((n >> 8).u8()) .> push(n.u8())

  fun ref _zeros(n: USize) =>
    var left = n
    while left > 0 do
      _data.push(0)
      left = left - 1
    end
