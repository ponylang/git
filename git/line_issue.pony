use "collections"

class val LineIssue
  """
  One line in the new file with at least one finding from DiffLines.check.
  The result keeps no file bytes.
  """
  let offset: USize
    """The number of lines before this line in the new file."""
  let trailing_whitespace: Bool
    """An inserted line ends in a space, tab or CR before LF or EOF."""
  let space_before_tab: Bool
    """An inserted nonblank line has a space before a tab in its indent."""
  let conflict_marker: Bool
    """An inserted line starts with a conflict marker."""
  let new_blank_at_end: Bool
    """
    The file ends with more blank lines than before. This line starts
    that run of blank lines. The line itself can be unchanged.
    """

  new val _create(
    line: USize,
    trailing: Bool,
    indent: Bool,
    marker: Bool,
    blank: Bool)
  =>
    offset = line
    trailing_whitespace = trailing
    space_before_tab = indent
    conflict_marker = marker
    new_blank_at_end = blank

primitive _CheckLines
  fun apply(
    before: _Lines box,
    after: _Lines box,
    changes: Array[LineChange] val)
    : Array[LineIssue] val ?
  =>
    let out = recover iso Array[LineIssue] end
    if changes.size() == 0 then return consume out end
    let blanks = _trailing_lines(after)?
    let first =
      if (blanks > 0) and (blanks > _trailing_lines(before)?) then
        after.size() - blanks
      else after.size()
      end
    var i: USize = 0
    for line in Range[USize].till(0, after.size()) do
      var added = false
      while i < changes.size() do
        let part = changes(i)?.after
        if line < part.offset then break end
        if line < (part.offset + part.count) then
          added = true
          break
        end
        i = i + 1
      end
      if added then
        let low = after.start(line)?
        let high = _end(after, line)?
        let data = after.data
        let trailing = (high > low) and _space(data(high - 1)?)
        let indent = _indent(data, low, high)?
        let marker = _marker(data, low, high)?
        if trailing or indent or marker or (line == first) then
          let blank = line == first
          let issue = LineIssue._create(line, trailing, indent, marker, blank)
          out.push(issue)
        end
      elseif line == first then
        out.push(LineIssue._create(line, false, false, false, true))
      end
    end
    consume out

  fun _end(lines: _Lines box, line: USize): USize ? =>
    let stop = lines.start(line + 1)?
    if lines.data(stop - 1)? == 10 then stop - 1 else stop end

  fun _space(byte: U8): Bool =>
    (byte == ' ') or (byte == 9) or (byte == 13)

  fun _trailing_lines(lines: _Lines box): USize ? =>
    var i = lines.size()
    while i > 0 do
      let low = lines.start(i - 1)?
      let high = _end(lines, i - 1)?
      for j in Range[USize].till(low, high) do
        if not _space(lines.data(j)?) then return lines.size() - i end
      end
      i = i - 1
    end
    lines.size()

  fun _indent(data: String, low: USize, high: USize): Bool ? =>
    // A blank line has no indentation to check.
    var stop = high
    while stop > low do
      if not _space(data(stop - 1)?) then break end
      stop = stop - 1
    end
    var space = false
    for i in Range[USize].till(low, stop) do
      match data(i)?
      | ' ' => space = true
      | 9 => if space then return true end
      else break
      end
    end
    false

  fun _marker(data: String, low: USize, high: USize): Bool ? =>
    if (high - low) < 7 then return false end
    let byte = data(low)?
    match byte
    | '<' | '>' =>
      if ((high - low) == 7) or (data(low + 7)? != ' ') then return false end
    | '=' | '|' =>
      if ((high - low) > 7) and not _space(data(low + 7)?) then return false end
    else
      return false
    end
    for i in Range[USize].till(low + 1, low + 7) do
      if data(i)? != byte then return false end
    end
    true
