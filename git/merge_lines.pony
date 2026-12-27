primitive LineConflict
  """
  The two sets of line changes touch or overlap and disagree.
  """
  fun string(): String =>
    """
    A diagnostic without file contents.
    """
    "The line changes conflict."

primitive MergeLines
  """
  Combine two edits to the same file. Supply the original body as base
  and the edited versions in either order. Handle file creation, deletion
  and mode changes separately.
  """
  fun apply(base: String, left: String, right: String)
    : (String | LineConflict | InvalidData)
  =>
    """
    Compare each side with the base using DiffLines and its limits.
    Return InvalidData if either comparison exceeds a limit, even if
    two inputs are equal. Apply identical edits to the same base range
    once. Require at least one unchanged base line between different
    edits from opposite sides. Otherwise return LineConflict.

    Preserve the exact bytes, including line endings. The result can
    retain an input and can exceed the input limits. Check the result
    before use. Repeated lines can align in different ways. Moving one
    line to two places can leave two copies.
    """
    try
      let a = DiffLines(base, left) as Array[LineChange] val
      let b = DiffLines(base, right) as Array[LineChange] val
      if a.size() == 0 then return right end
      if b.size() == 0 then return left end
      recover val _combine(base, a, b)? end
    else
      InvalidData
    end

  fun _combine(
    base: String,
    a: Array[LineChange] val,
    b: Array[LineChange] val)
    : (String ref | LineConflict) ?
  =>
    // Both comparisons have already checked the base line count.
    let lines = _Lines(base, USize.max_value())?
    let out = String
    var cursor: USize = 0
    var i: USize = 0
    var j: USize = 0
    while (i < a.size()) or (j < b.size()) do
      let edit =
        if i == a.size() then
          let next = b(j)?
          j = j + 1
          next
        elseif j == b.size() then
          let next = a(i)?
          i = i + 1
          next
        else
          let x = a(i)?
          let y = b(j)?
          if _end(x) < y.before.offset then
            i = i + 1
            x
          elseif _end(y) < x.before.offset then
            j = j + 1
            y
          elseif (x.before.offset == y.before.offset) and
            (x.before.count == y.before.count) and
            (x.after.bytes == y.after.bytes)
          then
            // Earlier edits can shift the same replacement on one side.
            i = i + 1
            j = j + 1
            x
          else
            return LineConflict
          end
        end
      let start = lines.start(edit.before.offset)?
      out .> append(base, cursor, start - cursor) .> append(edit.after.bytes)
      cursor = lines.start(_end(edit))?
    end
    out.append(base, cursor)
    out

  fun _end(edit: LineChange): USize =>
    edit.before.offset + edit.before.count
