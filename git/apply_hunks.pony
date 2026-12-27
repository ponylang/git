primitive ApplyHunks
  """
  Apply unified diff hunks to one file in memory.
  """
  fun apply(before: String, hunks: String): (String | InvalidData) =>
    """
    Supply the original bytes and raw hunks as from DiffLines.unified.
    Include no file headers or function names. Each hunk must contain
    an insertion or deletion. Counts of one can be explicit.
    Use decimal numbers without leading zeros.

    Require exact coordinates, context and deleted bytes. Preserve
    omitted lines without checking their contents. If hunks is empty,
    return the original bytes. A truncated stream can still be valid.
    Verify the original and result IDs when exact versions matter.

    Allow 16 MiB and 100,000 lines each for the original and result.
    Allow 40 MiB for the hunks. Return InvalidData for excess input
    or output, invalid hunks or a mismatch.
    """
    _run(before, hunks, false)

  fun reverse(after: String, hunks: String): (String | InvalidData) =>
    """
    Reconstruct the original bytes from the patched file and the same
    forward hunks used by apply. Require the context and inserted lines
    to match after. Restore deleted lines. Use the format, limits and
    errors of apply. An empty patch returns after. Check both object IDs
    when exact versions matter. Hunks can omit unchanged lines.
    """
    _run(after, hunks, true)

  fun _run(base: String, hunks: String, backwards: Bool)
    : (String | InvalidData)
  =>
    if (base.size() > _LineLimits.bytes()) or (hunks.size() > 41_943_040) then
      return InvalidData
    end
    try
      recover val
        let parser = _ApplyHunks(base, hunks, backwards)?
        if hunks.size() == 0 then base else parser()? end
      end
    else
      InvalidData
    end

class _ApplyHunks
  embed _base: _Lines
  let _data: String
  let _reverse: Bool
  let _out: String ref = String
  var _pos: USize = 0
  var _old: USize = 0
  var _fresh: USize = 0

  new create(base: String, hunks: String, backwards: Bool) ? =>
    _base = _Lines(base, _LineLimits.lines())?
    _reverse = backwards
    _data = hunks

  fun ref apply(): String ref ? =>
    while _pos < _data.size() do _hunk()? end
    _copy(_base.size())?
    _out

  fun ref _hunk() ? =>
    _expect("@@ -")?
    let left = _range()?
    _expect(" +")?
    let right = _range()?
    _expect(" @@\n")?
    (let old, var remove) = if _reverse then right else left end
    (let fresh, var add) = if _reverse then left else right end
    if (old -? _old) != (fresh -? _fresh) then error end
    _copy(old)?

    let from_base: U8 = if _reverse then '+' else '-' end
    var changed = false
    while (remove > 0) or (add > 0) do
      let kind = _data(_pos)?
      if (kind != ' ') and (kind != '-') and (kind != '+') then error end
      if kind != ' ' then changed = true end
      let start = _pos + 1
      _pos = _data.find("\n", start.isize())?.usize() + 1
      var size = _pos - start
      // The marker belongs to the preceding record, including context.
      if (_pos < _data.size()) and (_data(_pos)? == '\\') then
        _expect("\\ No newline at end of file\n")?
        size = size - 1
        if size == 0 then error end
      end
      if (kind == ' ') or (kind == from_base) then
        remove = remove -? 1
        _match_line(start, size)?
      end
      if kind != from_base then
        add = add -? 1
        _append(_data, start, size, 1)?
      end
    end
    if not changed then error end

  fun ref _match_line(start: USize, size: USize) ? =>
    let first = _base.start(_old)?
    _old = _old + 1
    if (_base.start(_old)? - first) != size then error end
    let cmp = _base.data.compare_sub(_data, size, first.isize(), start.isize())
    if cmp isnt Equal then error end

  fun ref _copy(stop: USize) ? =>
    if stop == _old then return end
    let first = _base.start(_old)?
    _append(_base.data, first, _base.start(stop)? - first, stop - _old)?
    _old = stop

  fun ref _append(data: String, start: USize, size: USize, lines: USize) ? =>
    // After an unterminated output line, only source lines can remain.
    if (_out.size() > 0) and (_out(_out.size() - 1)? != 10) then error end
    if (_out.size() + size) > _LineLimits.bytes() then error end
    _fresh = _fresh + lines
    if _fresh > _LineLimits.lines() then error end
    _out.append(data, start, size)

  fun ref _range(): (USize, USize) ? =>
    let first = _number()?
    let count =
      if _data(_pos)? == ',' then
        _pos = _pos + 1
        _number()?
      else
        USize(1)
      end
    // A zero count names the gap after first lines.
    let offset = if count == 0 then first else first -? 1 end
    if (offset + count) > _LineLimits.lines() then error end
    (offset, count)

  fun ref _number(): USize ? =>
    let start = _pos
    var value: USize = 0
    while _pos < _data.size() do
      let byte = _data(_pos)?
      if (byte < '0') or (byte > '9') then break end
      if (_pos > start) and (value == 0) then error end
      value = (value * 10) + (byte - '0').usize()
      if value > _LineLimits.lines() then error end
      _pos = _pos + 1
    end
    if start == _pos then error end
    value

  fun ref _expect(token: String) ? =>
    if not _data.at(token, _pos.isize()) then error end
    _pos = _pos + token.size()
