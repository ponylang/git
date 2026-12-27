use "pony_test"
use "collections"

class \nodoc\ iso _TestZlib is UnitTest
  fun name(): String => "zlib/blocks"

  fun apply(h: TestHelper) ? =>
    _check(h, "789ccb48cdc9c9cf80130031b0063d", "hellohellohello")?
    let text: String =
      recover val
        let s = String
        for i in Range[USize].till(0, 2000) do s.append("abcd") end
        s
      end
    _check(
      h,
      "789cedc3010d00000803a0acd7f7cf60106123b38daaaaaaaaaaaaaa3e7fb25006d5",
      text)?
    for n in [as USize: 0; 1; 65534; 65535; 65536; 131071].values() do
      let src: String =
        recover val String.from_array(Array[U8].init(255, n)) end
      let encoded = _Zlib.store(src)
      (let out, let stop) = _Inflate.inflate(encoded, 0, n)?
      h.assert_eq[String](src, out)
      h.assert_eq[USize](encoded.size(), stop)
    end
    let streams: _Inflate = _Inflate(2)
    let empty = _Hex.decode("7801030000000001")?
    streams.inflate(empty, 0, 0)?
    streams.inflate(empty, 0, 0)?
    try
      streams.inflate(empty, 0, 0)?
      h.fail("Accepted a third empty block")
    end
    // Only the end-of-block code is used. With 32 distance lengths,
    // the end-of-block code starts a new byte.
    let table =
      "01040000000010" +
      "0000000000000000000000000000000000000000000000000000000000000080"
    let suffix = "0000000000000001"
    let allowed = _Hex.decode("780105dd" + table + suffix)?
    (let decoded, let end_pos) = _Inflate.inflate(allowed, 0, 0)?
    h.assert_eq[String]("", decoded)
    h.assert_eq[USize](allowed.size(), end_pos)
    _reject(h, _Hex.decode("780105de" + table + suffix)?, 0)
    _reject(h, _Hex.decode("780105df" + table + "00" + suffix)?, 0)
    let valid = _Zlib.store("x")
    _reject(h, "x\x00" + valid.trim(2), 1)
    _reject(h, valid.trim(0, 5) + "\x00\x00" + valid.trim(7), 1)
    for bad in ["78010001000000"; "789c03020000000001"; "78000300"].values() do
      _reject(h, _Hex.decode(bad)?, 100)
    end

  fun _check(h: TestHelper, hex: String, src: String) ? =>
    let data = _Hex.decode(hex)?
    (let out, let stop) = _Inflate.inflate("!" + data + "tail", 1, src.size())?
    h.assert_eq[String](src, out)
    h.assert_eq[USize](data.size() + 1, stop)
    _reject(h, data, src.size() - 1)
    _reject(h, data.trim(0, data.size() - 1) + "!", src.size())
    for i in Range[USize].till(0, data.size()) do
      _reject(h, data.trim(0, i), src.size())
    end

  fun _reject(h: TestHelper, data: String, limit: USize) =>
    try
      _Inflate.inflate(data, 0, limit)?
      h.fail("Accepted invalid or oversized data")
    end
