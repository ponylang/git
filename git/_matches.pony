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
