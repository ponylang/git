use "collections"

class _CompareTrees
  let _before: _Objects
  let _after: _Objects
  let _reader: _TreeReader

  new create(before: _Objects, after: _Objects, reader: _TreeReader) =>
    _reader = reader
    _before = before
    _after = after

  fun ref same(changes: _Changes, old: String, fresh: String): Bool ? =>
    if old == fresh then return true end
    let a = _reader.entries(_before, old)?
    let b = _reader.entries(_after, fresh)?
    for (name, change) in changes.nodes.pairs() do
      match \exhaustive\ change
      | let sub: _Changes =>
        let left = _directory(a, name)
        let right = _directory(b, name)
        if (left is None) or (right is None) then return false end
        if not same(sub, left as String, right as String)? then return false end
      | let edit: Edit =>
        if a.contains(name) != b.contains(name) then return false end
        if a.contains(name) then
          if (a(name)?.mode != b(name)?.mode) or (a(name)?.id != b(name)?.id)
          then
            return false
          end
        end
      end
    end
    true

  fun _directory(list: Map[String, Entry] box, name: String): (String | None) =>
    if not list.contains(name) then return "" end
    try
      let e = list(name)?
      if e.mode == "40000" then e.id._raw()? end
    end
