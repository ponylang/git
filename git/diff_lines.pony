class val LineRange
  """
  A run of complete lines. The offset counts the lines before this
  range. A count of zero denotes a gap at that offset. The bytes
  include any line endings and can retain the entire input.
  """
  let offset: USize
  let count: USize
  let bytes: String

  new val _create(start: USize, n: USize, data: String) =>
    offset = start
    count = n
    bytes = data

class val LineChange
  """
  Replace the before range with the after range. For an insertion,
  before is empty. For a deletion, after is empty.
  """
  let before: LineRange
  let after: LineRange

  new val _create(old: LineRange, fresh: LineRange) =>
    before = old
    after = fresh

primitive DiffLines
  """
  Compare two raw file bodies as lines. An LF ends a line and belongs
  to that line. A nonempty tail counts as one more line. Preserve all
  bytes, including CR and NUL.
  """
  fun apply(before: String, after: String)
    : (Array[LineChange] val | InvalidData)
  =>
    """
    Return a shortest sequence of insertions and deletions in file
    order. Group consecutive edits into one change. Equal inputs
    within the limits give an empty array. Several shortest sequences
    can exist. The selected lines can differ from those in a Git diff.

    Allow 16 MiB and 100,000 lines per input. Strip common lines at
    both ends. If both sides still have lines, allow 2,048 insertions
    plus deletions. Allow 16,777,216 line comparisons in total. Each
    equal-length comparison also charges the length of one line to a
    128 MiB budget. Exceeding any limit gives InvalidData.
    """
    try _LineDiff(before, after)?()? else InvalidData end

class _Lines
  let data: String
  embed _offsets: Array[USize] = Array[USize]

  new create(body: String, limit: USize) ? =>
    data = body
    // One boundary per line plus the final end, even for an empty file.
    _offsets.push(0)
    for (i, byte) in data.array().pairs() do
      if byte == 10 then
        if _offsets.size() > limit then error end
        _offsets.push(i + 1)
      end
    end
    if _offsets(size())? < data.size() then
      if _offsets.size() > limit then error end
      _offsets.push(data.size())
    end

  fun size(): USize => _offsets.size() - 1

  fun start(line: USize): USize ? => _offsets(line)?

  fun range(low: USize, high: USize): LineRange ? =>
    LineRange._create(low, high - low, data.trim(start(low)?, start(high)?))

class _LineDiff
  embed _a: _Lines
  embed _b: _Lines
  let _edits: USize
  var _checks: USize
  var _work: USize
  embed _trace: Array[Array[U32]] = Array[Array[U32]]

  new create(
    before: String,
    after: String,
    bytes: USize = 16_777_216,
    lines: USize = 100_000,
    edits: USize = 2_048,
    checks: USize = 16_777_216,
    work: USize = 134_217_728)
    ?
  =>
    if (before.size() > bytes) or (after.size() > bytes) then error end
    _a = _Lines(before, lines)?
    _b = _Lines(after, lines)?
    _edits = edits
    _checks = checks
    _work = work

  fun ref apply(): Array[LineChange] val ? =>
    var first: USize = 0
    var n = _a.size()
    var m = _b.size()
    while (first < n) and (first < m) and _equal(first, first)? do
      first = first + 1
    end
    while (n > first) and (m > first) and _equal(n - 1, m - 1)? do
      n = n - 1
      m = m - 1
    end
    if (n == first) or (m == first) then
      if n == m then return recover val Array[LineChange] end end
      let change = _change(first, first, n, m)?
      return recover val [change] end
    end
    if (n.max(m) - n.min(m)) > _edits then error end
    _search(first, n, m)?

  fun ref _equal(x: USize, y: USize): Bool ? =>
    _checks = _checks -? 1
    let i = _a.start(x)?
    let j = _b.start(y)?
    let length = _a.start(x + 1)? - i
    if length != (_b.start(y + 1)? - j) then return false end
    _work = _work -? length
    _a.data.compare_sub(_b.data, length, i.isize(), j.isize()) is Equal

  fun _change(x: USize, y: USize, n: USize, m: USize): LineChange ? =>
    LineChange._create(_a.range(x, n)?, _b.range(y, m)?)

  fun ref _search(first: USize, n: USize, m: USize): Array[LineChange] val ? =>
    // Myers search. Row d holds the furthest line x reached in a after
    // j deletions and d-j insertions. Then y = x + d - 2*j in b.
    // The input and edit limits bound x by 102,048, even past the end.
    _trace.push([first.u32()])
    var d: USize = 1
    while d <= _edits do
      let previous = _trace(d - 1)?
      let row = Array[U32](d + 1)
      var j: USize = 0
      while j <= d do
        var x =
          if _deletion(previous, j)? then previous(j - 1)?.usize() + 1
          else previous(j)?.usize()
          end
        var y = (x + d) - (2 * j)
        while (x < n) and (y < m) and _equal(x, y)? do
          x = x + 1
          y = y + 1
        end
        if (x == n) and (y == m) then return _changes(j, n, m)? end
        row.push(x.u32())
        j = j + 1
      end
      _trace.push(row)
      d = d + 1
    end
    error

  fun _deletion(row: Array[U32] box, j: USize): Bool ? =>
    (j > 0) and ((j == row.size()) or (row(j - 1)? >= row(j)?))

  fun ref _changes(deletions: USize, n: USize, m: USize)
    : Array[LineChange] val ?
  =>
    let changes = recover iso Array[LineChange] end
    var j = deletions
    var x = n
    var y = m
    var high_x = n
    var high_y = m
    while _trace.size() > 0 do
      let previous = _trace.pop()?
      let remove = _deletion(previous, j)?
      if remove then j = j - 1 end
      let a = previous(j)?.usize()
      let b = (a + _trace.size()) - (2 * j)
      let end_x = if remove then a + 1 else a end
      // The search excludes the common suffix, so the last edit ends
      // at (n, m). Each gap of equal lines closes a nonempty run.
      if end_x < x then
        changes.push(_change(x, y, high_x, high_y)?)
        high_x = end_x
        high_y = if remove then b else b + 1 end
      end
      x = a
      y = b
    end
    changes.push(_change(x, y, high_x, high_y)?)
    changes.reverse_in_place()
    consume changes
