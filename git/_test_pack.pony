use "pony_test"
use "collections"

class \nodoc\ iso _TestPack is UnitTest
  fun name(): String => "pack/deltas"

  fun apply(h: TestHelper) ? =>
    let base = _Object(3, "abc")?
    let result = _Object(3, "abcd")?
    let delta = _Zlib.store(_Hex.decode("030490030164")?)
    let full: String = "3" + _Zlib.store("abc")
    let ofs: String = "f" + String.from_array([full.size().u8()]) + delta
    let fwd: String = "v" + base.id + delta
    for entries in [as String: full + ofs; fwd + full].values() do
      let pack = _pack(entries)?
      h.assert_eq[String](
        "abcd",
        _Pack(_Budget(13)).read(pack)?(result.id)?.body)
      let last = pack.size() - 1
      let flipped: String = String.from_array([pack(last)? xor 1])
      _reject(h, pack.trim(0, last) + flipped, 13)
      _reject(h, pack, 12)
      _reject(h, pack.trim(0, pack.size() - 1), 13)
      _reject(h, _pack(entries + "x")?, 14)
    end
    _reject(h, _pack(full + "f\x01" + delta)?, 100)
    _reject(h, _pack("v" + result.id + delta + full)?, 100)
    for hex in ["030100"; "03019004"; "0301910301"; "03020161"].values() do
      try
        _Delta(base, _Hex.decode(hex)?, 10)?
        h.fail("Invalid delta " + hex)
      end
    end
    let big: String =
      recover val String.from_array(Array[U8].init(42, 65536)) end
    let code = _Hex.decode("80800480800480")?
    h.assert_eq[String](big, _Delta(_Object(3, big)?, code, 65536)?.body)
    let written = _WritePack(recover val [base; result] end)?
    h.assert_eq[String]("abc", _Pack(_Budget(7)).read(written)?(base.id)?.body)

    h.assert_eq[USize](65, _Pack.read(_chain(64)?)?.size())
    _reject(h, _chain(65)?, 1024)

  fun _chain(count: U8): String ? =>
    var previous = _Object(3, "x")?
    var entries: String = "1" + _Zlib.store("x")
    for i in Range[U8].till(0, count) do
      let value: String = String.from_array([i])
      let delta = _Zlib.store("\x01\x01\x01" + value)
      entries = "t" + previous.id + delta + entries
      previous = _Object(3, value)?
    end
    let n: String = String.from_array([count + 1])
    let data: String = "PACK\x00\x00\x00\x02\x00\x00\x00" + n + entries
    data + _Sha1(data)?

  fun _pack(entries: String): String ? =>
    let data: String = "PACK\x00\x00\x00\x02\x00\x00\x00\x02" + entries
    data + _Sha1(data)?

  fun _reject(h: TestHelper, pack: String, limit: USize) =>
    try
      _Pack(_Budget(limit)).read(pack)?
      h.fail("Accepted invalid or oversized pack")
    end

class \nodoc\ iso _TestBudget is UnitTest
  fun name(): String => "pack/shared-budget"

  fun apply(h: TestHelper) ? =>
    let obj = _Object(3, "abc")?
    let pack = _WritePack(recover val [obj] end)?
    let loose = _Zlib.store("blob 3\x00abc")
    let total = (pack.size() * 2) + loose.size()
    let exact: _Budget = _Budget(16, total, 3)
    _load(pack, loose, exact)?
    h.assert_eq[USize](0, exact.encoded)
    h.assert_eq[USize](0, exact.decoded)
    h.assert_eq[USize](0, exact.objects)
    for budget in
      [ as _Budget: _Budget(15, total, 3); _Budget(16, total - 1, 3)
        _Budget(16, total, 2)].values()
    do
      try
        _load(pack, loose, budget)?
        h.fail("Exceeded shared budget")
      end
    end
    for bad in
      [ as String: _Zlib.store("blob 4\x00abc"); loose + "x"
        _Zlib.store("blob 03\x00abc"); _Zlib.store("other 3\x00abc")].values()
    do
      try
        _Loose(bad, _Budget)?
        h.fail("Accepted malformed loose object")
      end
    end

  fun _load(pack: String, loose: String, budget: _Budget) ? =>
    _Pack(budget).read(pack)?
    _Pack(budget).read(pack)?
    _Loose(loose, budget)?
