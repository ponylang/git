use "collections"

class _Matches
  let prefix: String
  let first: String
  let _last: String
  let _zero: String
  let _limit: USize
  embed _names: Set[String] = Set[String]

  new create(text: String, limit: USize = 100_000) ? =>
    let n = text.size()
    if (n < 4) or (n > 40) then error end
    prefix = text
    // An odd-length prefix fixes the high nibble of its last byte.
    first = _Hex.decode(text + _Names.zero().trim(n))?
    let high = "ffffffffffffffffffffffffffffffffffffffff"
    _last = _Hex.decode(text + high.trim(n))?
    _zero = _Names.raw_zero()
    _limit = limit

  fun ref add(raw: String): Bool ? =>
    if (raw < first) or (raw > _last) then return false end
    if raw != _zero then _names.set(raw) end
    if _names.size() > _limit then error end
    true

  fun ref scan(objects: _Objects): (Array[ObjectId] val | GitError) =>
    try
      if prefix.size() == 40 then
        if objects.contains(first) then add(first)? end
      else
        for raw in objects.keys() do add(raw)? end
      end
      result()
    else
      InvalidData
    end

  fun result(): Array[ObjectId] val =>
    let names = Array[String](_names.size())
    for raw in _names.values() do names.push(raw) end
    _SortedIds(names)

primitive _SortedIds
  fun apply(names: Array[String]): Array[ObjectId] val =>
    let ids = recover iso Array[ObjectId](names.size()) end
    for raw in Sort[Array[String], String](names).values() do
      ids.push(ObjectId._create(raw))
    end
    consume ids

primitive _ShortId
  fun prefix(id: ObjectId, minimum: USize): String ? =>
    if (minimum < 4) or (minimum > 40) then error end
    id.hex.trim(0, minimum)

  fun apply(
    id: ObjectId,
    minimum: USize,
    matches: (Array[ObjectId] val | GitError))
    : (String | GitError)
  =>
    let ids =
      match \exhaustive\ matches
      | let found: Array[ObjectId] val => found
      | let err: GitError => return err
      end
    for (i, item) in ids.pairs() do
      if item != id then continue end
      // All names with a common prefix are adjacent in the sorted list.
      try
        var n = minimum
        if i > 0 then n = _extend(id.hex, ids(i - 1)?.hex, n)? end
        if (i + 1) < ids.size() then
          n = n.max(_extend(id.hex, ids(i + 1)?.hex, minimum)?)
        end
        return id.hex.trim(0, n)
      else
        return InvalidData
      end
    end
    MissingObject

  fun _extend(hex: String, other: String, minimum: USize): USize ? =>
    var n = minimum
    while hex(n)? == other(n)? do n = n + 1 end
    n + 1
