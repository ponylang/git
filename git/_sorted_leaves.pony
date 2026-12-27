use "collections"

class val _PathRow is Comparable[_PathRow]
  let leaf: TreeLeaf

  new val create(item: TreeLeaf) => leaf = item

  fun eq(that: _PathRow box): Bool => leaf.path == that.leaf.path
  fun lt(that: _PathRow box): Bool => leaf.path < that.leaf.path

primitive _SortedLeaves
  fun apply(leaves: Array[TreeLeaf] box, count: USize, bytes: USize)
    : Array[_PathRow] val ?
  =>
    if leaves.size() > count then error end
    var remaining = bytes
    for leaf in leaves.values() do
      remaining = remaining -? leaf.path.size()
      // A snapshot can contain a zero ID.
      if leaf.entry.id.hex == _Names.zero() then error end
    end
    let pending = recover iso Array[_PathRow](leaves.size()) end
    var ordered = true
    var last = ""
    for leaf in leaves.values() do
      if ordered and (leaf.path < last) then ordered = false end
      last = leaf.path
      pending.push(_PathRow(leaf))
    end
    recover val
      let rows: Array[_PathRow] = consume pending
      if not ordered then Sort[Array[_PathRow], _PathRow](rows) end
      var previous = ""
      for row in rows.values() do
        if row.leaf.path == previous then error end
        previous = row.leaf.path
      end
      rows
    end
