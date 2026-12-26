primitive _Hex
  fun digit(n: U8): U8 =>
    if n < 10 then '0' + n else ('a' - 10) + n end

  fun apply(data: String): String =>
    let out = recover iso String(data.size() * 2) end
    for b in data.values() do
      out.push(digit(b >> 4))
      out.push(digit(b and 15))
    end
    consume out

  fun nibble(b: U8): U8 ? =>
    if (b >= '0') and (b <= '9') then b - '0'
    elseif (b >= 'a') and (b <= 'f') then (b - 'a') + 10
    else error
    end

  fun decode(data: String): String ? =>
    let out = recover iso String(data.size() / 2) end
    var i: USize = 0
    while i < data.size() do
      out.push((nibble(data(i)?)? << 4) or nibble(data(i + 1)?)?)
      i = i + 2
    end
    consume out
