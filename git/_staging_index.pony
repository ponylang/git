primitive _StagingIndex
  fun limit(): USize => 16_777_216

  fun apply(
    data: String,
    path_budget: USize = _StagingIndex.limit(),
    max_entries: USize = 100_000)
    : (Array[IndexEntry] val | InvalidData | Unsupported)
  =>
    if (data.size() < 32) or (data.size() > limit()) then return InvalidData end
    try
      let start = data.size() - 20
      let sum = data.trim(start)
      let body = data.trim(0, start)
      let input = _Cursor(body)
      if input.take(4)? != "DIRC" then error end
      if _Hex(sum) == _Names.zero() then return Unsupported end
      if _Sha1(body)? != sum then error end
      let version = input.word()?
      if (version < 2) or (version > 4) then return Unsupported end
      let count = input.word()?
      if (count > max_entries) or (count > ((body.size() - 12) / 64)) then
        error
      end
      var remaining = path_budget
      var previous = ""
      var last_stage: U8 = 0
      let result = recover iso Array[IndexEntry](count) end
      var i: USize = 0
      while i < count do
        let offset = input.pos
        input.take(24)?
        let mode =
          match input.word()?
          | 0x81a4 => "100644"
          | 0x81ed => "100755"
          | 0xa000 => "120000"
          | 0xe000 => "160000"
          | 0x4000 => return Unsupported
          else error
          end
        input.take(12)?
        let id = ObjectId._create(input.take(20)?)
        if id.hex == _Names.zero() then error end
        let flags = _short(input)?
        let extra: USize =
          if (flags and 0x4000) != 0 then
            if version == 2 then error end
            let extended = _short(input)?
            if (extended and 0x9fff) != 0 then error end
            extended
          else
            0
          end
        let path = _path(input, version, previous, remaining)?
        // A split index can omit names on entries from the shared file.
        if path.size() == 0 then return Unsupported end
        if path.size().min(0xfff) != (flags and 0xfff) then error end
        remaining = remaining - path.size()
        _Path.validate(path)?
        if version != 4 then
          while ((input.pos - offset) % 8) != 0 do
            if input.byte()? != 0 then error end
          end
        end
        let entry = IndexEntry._create(path, mode, id, flags, extra)
        if (path < previous) or
          ((path == previous) and
            ((last_stage == 0) or (entry.stage <= last_stage)))
        then
          error
        end
        result.push(entry)
        previous = path
        last_stage = entry.stage
        i = i + 1
      end
      while input.pos < body.size() do
        let first = input.take(4)?(0)?
        let size = input.word()?
        input.take(size)?
        if (first < 'A') or (first > 'Z') then return Unsupported end
      end
      consume result
    else
      InvalidData
    end

  fun _short(input: _Cursor): USize ? =>
    (input.byte()? << 8) or input.byte()?

  fun _path(input: _Cursor, version: USize, previous: String, remaining: USize)
    : String ?
  =>
    let keep =
      if version == 4 then previous.size() -? input.ofs_number()?
      else USize(0)
      end
    let end_pos = input.data.find("\x00", input.pos.isize())?.usize()
    let size = end_pos - input.pos
    if (size + keep) > remaining.min(_Path.max_bytes()) then error end
    let suffix = input.take(size)?
    input.byte()?
    if keep == 0 then suffix.clone() else previous.trim(0, keep) + suffix end
