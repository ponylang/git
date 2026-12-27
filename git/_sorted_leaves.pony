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

  fun descendant(rows: Array[_PathRow] val, start: USize, path: String)
    : (String | None) ?
  =>
    if start == rows.size() then return end
    let next = rows(start)?.leaf.path
    if not next.at(path) then return end
    // The sorted paths are unique. A slash makes this file a directory.
    let b = next(path.size())?
    if b == '/' then return next end
    if b > '/' then return end

    // In byte order, "a." separates "a" from "a/b".
    let prefix: String = path + "/"
    var lo = start + 1
    var hi = rows.size()
    while lo < hi do
      let mid = lo + ((hi - lo) / 2)
      if rows(mid)?.leaf.path < prefix then lo = mid + 1 else hi = mid end
    end
    if (lo < rows.size()) and rows(lo)?.leaf.path.at(prefix) then
      rows(lo)?.leaf.path
    end
