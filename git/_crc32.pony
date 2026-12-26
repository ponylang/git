use "collections"

class _Crc32
  """
  Compute CRC-32/ISO-HDLC independently for each byte string.
  """
  embed _table: Array[U32] = Array[U32](256)

  new create() =>
    for i in Range[U32].till(0, 256) do
      var r = i
      for bit in Range[USize].till(0, 8) do
        let mask = if (r and 1) == 1 then U32(0xedb88320) else U32(0) end
        r = (r >> 1) xor mask
      end
      _table.push(r)
    end

  fun apply(data: String box): U32 ? =>
    var sum = U32.max_value()
    for byte in data.values() do
      sum = (sum >> 8) xor _table((sum.u8() xor byte).usize())?
    end
    not sum
