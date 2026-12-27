class val PathConflict
  """
  A conflict between two changes to a tree. The paths contain raw bytes.
  """
  let path: String
    """The disputed path or the file that also serves as a directory."""
  let descendant: (String | None)
    """The first path below that file, or None for a same-path conflict."""

  new val _create(name: String, child: (String | None) = None) =>
    path = name.clone()
    descendant =
      match child
      | let value: String => recover val value.clone() end
      end

  fun string(): String =>
    """
    A diagnostic without paths.
    """
    "The tree changes conflict."

primitive MergeLeaves
  """
  Combine two sets of tree changes relative to a common base.
  """
  fun apply(
    base: Array[TreeLeaf] box,
    left: Array[TreeLeaf] box,
    right: Array[TreeLeaf] box)
    : (Array[TreeLeaf] val | PathConflict | InvalidRequest)
  =>
    """
    Supply a common ancestor as base and two revisions as left and right.
    Use complete lists from the same root. Each list can contain leaves
    in any order. A missing path means deletion.
    Compare mode and ID together. Keep matching sides once.
    When one side matches the base, take the other. Do not look up
    objects, merge file contents or infer renames.

    Return InvalidRequest before any conflict for duplicate paths, zero
    IDs, a file that also serves as a directory, more than 100,000 leaves
    or more than 16 MiB of full paths in any one input.

    PathConflict.path gives the first path where both sides differ from
    each other and from the base. If no individual path conflicts, report
    the first selected file that also serves as a directory. Use raw byte
    order for paths and descendants.

    On success return the selected leaves in raw path order. The result
    can retain input buffers and exceed the limits of a writer. The
    input arrays stay unchanged.
    """
    _merge(base, left, right, false)

  fun merge_modes(
    base: Array[TreeLeaf] box,
    left: Array[TreeLeaf] box,
    right: Array[TreeLeaf] box)
    : (Array[TreeLeaf] val | PathConflict | InvalidRequest)
  =>
    """
    Merge the executable bit separately from the blob ID when all
    three trees have a regular file at the same path. Keep a mode
    change from either side. Keep matching blob IDs or take the
    changed ID if only one side changed it. Two different edits to
    the contents still conflict.

    Both methods use the same input limits. For other paths, follow
    the merge rules of apply. Review the result before running a file.
    A mode change can make the other side's new contents executable.
    """
    _merge(base, left, right, true)

  fun _merge(
    base: Array[TreeLeaf] box,
    left: Array[TreeLeaf] box,
    right: Array[TreeLeaf] box,
    separate: Bool)
    : (Array[TreeLeaf] val | PathConflict | InvalidRequest)
  =>
    try
      let a = _LeafCursor(base)?
      let b = _LeafCursor(left)?
      let c = _LeafCursor(right)?
      let selected = recover iso Array[_PathRow] end
      while true do
        let path = a.first(b.first(c.first("")?)?)?
        if path.size() == 0 then break end
        let old = a.take(path)?
        let x = b.take(path)?
        let y = c.take(path)?
        let choice =
          if _same(x, y) then x
          elseif _same(x, old) then y
          elseif _same(y, old) then x
          elseif separate then
            match \exhaustive\ _combine(old, x, y)?
            | let combined: _PathRow => combined
            | None => return PathConflict._create(path)
            end
          else return PathConflict._create(path)
          end
        match choice
        | let row: _PathRow => selected.push(row)
        end
      end
      _finish(consume selected)?
    else
      InvalidRequest
    end

  fun _combine(
    base: (_PathRow | None),
    left: (_PathRow | None),
    right: (_PathRow | None))
    : (_PathRow | None) ?
  =>
    match (base, left, right)
    | (let old: _PathRow, let x: _PathRow, let y: _PathRow) =>
      let a = old.leaf.entry
      let b = x.leaf.entry
      let c = y.leaf.entry
      if not (_regular(a) and _regular(b) and _regular(c)) then return None end
      let id =
        if (b.id == c.id) or (c.id == a.id) then b.id
        elseif b.id == a.id then c.id
        else return None
        end
      let mode = if b.mode == a.mode then c.mode else b.mode end
      if (b.id == id) and (b.mode == mode) then return x end
      if (c.id == id) and (c.mode == mode) then return y end
      _PathRow(TreeLeaf(old.leaf.path, id, mode)?)
    end

  fun _regular(entry: Entry): Bool =>
    (entry.mode == "100644") or (entry.mode == "100755")

  fun _same(a: (_PathRow | None), b: (_PathRow | None)): Bool =>
    match (a, b)
    | (None, None) => true
    | (let x: _PathRow, let y: _PathRow) =>
      let l = x.leaf.entry
      let r = y.leaf.entry
      (l.mode == r.mode) and (l.id == r.id)
    else
      false
    end

  fun _finish(rows: Array[_PathRow] val)
    : (Array[TreeLeaf] val | PathConflict) ?
  =>
    let result = recover iso Array[TreeLeaf](rows.size()) end
    for (i, row) in rows.pairs() do
      let path = row.leaf.path
      match _SortedLeaves.descendant(rows, i + 1, path)?
      | let child: String => return PathConflict._create(path, child)
      end
      result.push(row.leaf)
    end
    consume result

class _LeafCursor
  let _rows: Array[_PathRow] val
  var _next: USize = 0

  new create(leaves: Array[TreeLeaf] box) ? =>
    _rows = _SortedLeaves(leaves, _Tree.limit(), 16_777_216)?
    for (i, row) in _rows.pairs() do
      if _SortedLeaves.descendant(_rows, i + 1, row.leaf.path)? isnt None then
        error
      end
    end

  fun first(other: String): String ? =>
    // The empty path marks an exhausted cursor.
    if _next == _rows.size() then return other end
    let path = _rows(_next)?.leaf.path
    if (other.size() == 0) or (path < other) then path else other end

  fun ref take(path: String): (_PathRow | None) ? =>
    if _next < _rows.size() then
      let row = _rows(_next)?
      if row.leaf.path == path then
        _next = _next + 1
        return row
      end
    end
