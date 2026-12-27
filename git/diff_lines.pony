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

class val LineStats
  """
  The number of lines inserted and deleted in a shortest line diff.
  Replacing one line with another counts as one deletion and one insertion.
  """
  let insertions: USize
  let deletions: USize

  new val _create(added: USize, removed: USize) =>
    insertions = added
    deletions = removed

primitive BinaryDiff
  """
  The bodies differ and at least one has a NUL in its first 8,000 bytes.
  """

primitive DiffLines
  """
  Compare two raw file bodies as lines. An LF ends a line and belongs
  to that line. A nonempty tail counts as one more line. Preserve all
  bytes, including CR and NUL. Only numstat checks for binary data.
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

  fun check(before: String, after: String)
    : (Array[LineIssue] val | InvalidData)
  =>
    """
    Report whitespace and conflict markers in file order. Use the line
    alignment and limits of apply. Check inserted lines for trailing
    spaces, tabs and CR, including CR in CRLF. Check indentation for a
    space before a tab in the initial run of spaces and tabs on a
    nonblank line.

    Check only the start of an inserted line for conflict markers.
    Flag seven identical < or > bytes followed by a space. Flag seven
    identical = or | bytes followed by space, tab, CR or the end of
    the line.

    If the number of trailing blank lines grows, flag the first line
    of that run even if unchanged. A blank line contains only spaces,
    tabs or CR, or no content before LF. Use these fixed rules for
    all files. Ignore Git configuration and attributes.
    """
    try _LineDiff(before, after)?.check()? else InvalidData end

  fun numstat(before: String, after: String)
    : (LineStats | BinaryDiff | None | InvalidData)
  =>
    """
    Return InvalidData if either body exceeds 16 MiB. Return None for
    equal bodies. For different bodies, return BinaryDiff if either
    has a NUL in the first 8,000 bytes. These checks ignore file names,
    modes, attributes and Git configuration. For all other inputs,
    count changed lines with the same rules and limits as stats.
    """
    if (before.size() > _LineLimits.bytes()) or
      (after.size() > _LineLimits.bytes())
    then
      return InvalidData
    end
    if before == after then return None end
    if _BinaryBody(before) or _BinaryBody(after) then return BinaryDiff end
    stats(before, after)

  fun stats(before: String, after: String): (LineStats | InvalidData) =>
    """
    Count inserted and deleted lines using the rules and limits of apply.
    Treat all bytes as text. Equal inputs within the limits give two zeros.
    This call counts changes without storing the full edit history.
    The result does not retain the input bytes.
    """
    try _LineDiff(before, after)?.stats()? else InvalidData end

  fun unified(before: String, after: String, context: USize = 3)
    : (String | InvalidData)
  =>
    """
    Render the changes from apply as unified diff hunks. Omit file headers
    and function names. Include up to context unchanged lines on each side.
    Join hunks whose context overlaps or touches. Return an empty string for
    equal inputs within the limits. Use the same limits and choice of
    changed lines as apply.

    Keep raw bytes, including control characters. Mark each unterminated
    line with a newline and a separate "\\ No newline at end of file" line.
    Check the contents before displaying or logging them.
    """
    try
      recover val _LineDiff(before, after)?.unified(context)? end
    else
      InvalidData
    end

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

  fun emit(out: String ref, prefix: U8, low: USize, high: USize) ? =>
    var i = low
    while i < high do
      let first = start(i)?
      i = i + 1
      let last = start(i)?
      out .> push(prefix) .> append(data, first, last - first)
      if data(last - 1)? != 10 then
        out.append("\n\\ No newline at end of file\n")
      end
    end

primitive _LineLimits
  fun bytes(): USize => 16_777_216
  fun lines(): USize => 100_000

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
    bytes: USize = _LineLimits.bytes(),
    lines: USize = _LineLimits.lines(),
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

  fun ref _bounds(): (USize, USize, USize) ? =>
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
    if (n > first) and (m > first) and ((n.max(m) - n.min(m)) > _edits) then
      error
    end
    (first, n, m)

  fun ref check(): Array[LineIssue] val ? =>
    let changes = apply()?
    _CheckLines(_a, _b, changes)?

  fun ref stats(): LineStats ? =>
    (let first, let n, let m) = _bounds()?
    if (n == first) or (m == first) then
      return LineStats._create(m - first, n - first)
    end
    _search(first, n, m, false)?

  fun ref apply(): Array[LineChange] val ? =>
    (let first, let n, let m) = _bounds()?
    if (n == first) or (m == first) then
      if n == m then return recover val Array[LineChange] end end
      let change = _change(first, first, n, m)?
      return recover val [change] end
    end
    let counts = _search(first, n, m, true)?
    _changes(counts.deletions, n, m)?

  fun ref unified(context: USize): String ref ? =>
    let changes = apply()?
    let out = String
    let margin = context.min(_a.size().max(_b.size()))
    var i: USize = 0
    while i < changes.size() do
      let first = changes(i)?
      let leading = margin.min(first.before.offset)
      let old = first.before.offset - leading
      let fresh = first.after.offset - leading
      var last = first
      var j = i + 1
      while j < changes.size() do
        let next = changes(j)?
        let gap = next.before.offset - _end(last.before)
        if gap > (2 * margin) then break end
        last = next
        j = j + 1
      end
      let trailing = margin.min(_a.size() - _end(last.before))
      let stop = _end(last.before) + trailing
      out.append("@@ -")
      _coordinates(out, old, stop - old)
      out.append(" +")
      _coordinates(out, fresh, (_end(last.after) + trailing) - fresh)
      out.append(" @@\n")
      var line = old
      while i < j do
        let edit = changes(i)?
        _a.emit(out, ' ', line, edit.before.offset)?
        line = _end(edit.before)
        _a.emit(out, '-', edit.before.offset, line)?
        _b.emit(out, '+', edit.after.offset, _end(edit.after))?
        i = i + 1
      end
      _a.emit(out, ' ', line, stop)?
    end
    out

  fun _end(span: LineRange): USize => span.offset + span.count

  fun _coordinates(out: String ref, offset: USize, count: USize) =>
    let first = if count == 0 then offset else offset + 1 end
    out.append(first.string())
    if count != 1 then out .> push(',') .> append(count.string()) end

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

  fun ref _search(first: USize, n: USize, m: USize, trace: Bool): LineStats ? =>
    // Myers search. Row d holds the furthest line x reached in a after
    // j deletions and d-j insertions. Then y = x + d - 2*j in b.
    // The input and edit limits bound x by 102,048, even past the end.
    var previous: Array[U32] = [first.u32()]
    var row = Array[U32](2)
    var d: USize = 1
    while d <= _edits do
      if trace then _trace.push(previous) end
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
        if (x == n) and (y == m) then
          return LineStats._create(d - j, j)
        end
        row.push(x.u32())
        j = j + 1
      end
      if d == _edits then error end
      // Only backtracking needs older rows.
      let spare = previous
      previous = row
      row = if trace then Array[U32](d + 2) else spare .> clear() end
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
