primitive _Ustar
  """
  Encode directories and regular files with raw byte names. The caller
  supplies unique, nonempty relative paths without NUL, backslashes,
  empty components, "." or "..". Parents precede their children.
  """
  fun apply(
    dirs: Array[String] box,
    files: Array[(String, String, Bool)] box,
    limit: USize)
    : (String ref | None) ?
  =>
    var left = limit -? 1024
    for path in dirs.values() do
      if _split(path)? is None then return None end
      left = left -? 512
    end
    for (path, data, _) in files.values() do
      if _split(path)? is None then return None end
      left = ((left -? 512) -? data.size()) -? _padding(data.size())
    end
    let out = String(limit - left)
    let zeros = String(1024)
    while zeros.size() < 1024 do zeros.push(0) end
    for path in dirs.values() do
      _header(out, zeros, path, '5', true, 0)?
    end
    for (path, data, executable) in files.values() do
      _header(out, zeros, path, '0', executable, data.size())?
      out .> append(data) .> append(zeros, 0, _padding(data.size()))
    end
    out.append(zeros)
    out

  fun _padding(size: USize): USize => (512 - (size % 512)) % 512

  fun _split(path: String): (USize | None) ? =>
    if path.size() <= 100 then return USize(0) end
    if path.size() > 256 then return None end
    // The last slash can fall beyond the prefix field.
    var i = (path.size() - 1).min(155)
    while (i > 0) and ((path.size() - i) <= 101) do
      if path(i)? == '/' then return i end
      i = i - 1
    end
    None

  fun _header(
    out: String ref,
    zeros: String box,
    path: String,
    kind: U8,
    executable: Bool,
    size: USize)
    ?
  =>
    let start = out.size()
    let prefix = _split(path)? as USize
    let name = if prefix == 0 then USize(0) else prefix + 1 end
    out .> append(path, name)
      .> append(zeros, 0, 100 - (path.size() - name))
      .> append(if executable then "0000755\x00" else "0000644\x00" end)
      .> append("0000000\x000000000\x00")
      .> append("00000000000\x00")
    _octal(out, start + 124, 11, size)?
    out .> append("00000000000\x00        ")
      .> push(kind)
      .> append(zeros, 0, 100)
      .> append("ustar\x0000")
      .> append(zeros, 0, 80)
      .> append(path, 0, prefix)
      .> append(zeros, 0, 167 - prefix)

    // The checksum includes eight spaces in its own field.
    var sum: USize = 0
    var i = start
    while i < (start + 512) do
      sum = sum + out(i)?.usize()
      i = i + 1
    end
    _octal(out, start + 148, 6, sum)?
    out(start + 154)? = 0

  fun _octal(out: String ref, start: USize, width: USize, n: USize) ? =>
    var i = width
    var value = n
    while i > 0 do
      i = i - 1
      out(start + i)? = '0' + (value and 7).u8()
      value = value >> 3
    end
    if value != 0 then error end
