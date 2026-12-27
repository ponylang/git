class val GitTime
  """
  A timestamp from a Git identity header. The offset is in minutes east
  of UTC. The seconds count starts at the Unix epoch and already accounts
  for the offset. Both +0000 and -0000 give zero minutes.
  """
  let seconds: U64
  let offset_minutes: I16

  new val _parse(header: String) ? =>
    let close = header.find(">")?.usize()
    // After '>' expect a space, 1 to 20 digits, a space and ±HHMM.
    let remaining = header.size() - close
    if (remaining < 9) or (remaining > 28) then error end
    let start = close + 2
    let stop = header.size() - 6
    if (header(close + 1)? != ' ') or (header(stop)? != ' ') or
      ((header(start)? == '0') and ((stop - start) > 1))
    then
      error
    end
    var n: U64 = 0
    var pos = start
    while pos < stop do
      n = (n *? 10) +? _TimeDigit(header(pos)?)?.u64()
      pos = pos + 1
    end
    seconds = n
    let hours = _TimeDigit.pair(header, stop + 2)?
    let minutes = _TimeDigit.pair(header, stop + 4)?
    if (hours > 23) or (minutes > 59) then error end
    let offset = (hours * 60) + minutes
    offset_minutes =
      match header(stop + 1)?
      | '+' => offset
      | '-' => -offset
      else error
      end

primitive _TimeDigit
  fun apply(byte: U8): I16 ? =>
    if (byte < '0') or (byte > '9') then error end
    (byte - '0').i16()

  fun pair(header: String, pos: USize): I16 ? =>
    (apply(header(pos)?)? * 10) + apply(header(pos + 1)?)?
