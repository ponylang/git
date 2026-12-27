use "pony_test"

class \nodoc\ iso _TestWriteIndex is UnitTest
  fun name(): String => "git/build-index"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "data")?
    let empty = _Object(2, "")?
    let root = _DiffFixture(empty, [])?
    let blank = root.index_bytes() as String
    h.assert_eq[USize](32, blank.size())
    h.assert_eq[String](String.from_array([0; 0; 0; 0]), blank.trim(8, 12))
    h.assert_eq[String]("DIRC\x00\x00\x00\x02", blank.trim(0, 8))
    h.assert_eq[String](_Sha1(blank.trim(0, 12))?, blank.trim(12))
    h.assert_true(_WriteIndex(31)(root._store(), empty.id) is InvalidData)
    let one = _Object(2, "100755 a\x00" + blob.id)?
    let snap = _DiffFixture(one, [])?
    let encoded = snap.index_bytes() as String
    h.assert_eq[USize](96, encoded.size())
    h.assert_eq[String](String.from_array([0; 0; 0; 1]), encoded.trim(8, 12))
    for byte in encoded.trim(12, 38).values() do h.assert_eq[U8](0, byte) end
    for byte in encoded.trim(40, 52).values() do h.assert_eq[U8](0, byte) end
    h.assert_eq[U8](0x81, encoded(38)?)
    h.assert_eq[U8](0xed, encoded(39)?)
    h.assert_eq[String](blob.id, encoded.trim(52, 72))
    h.assert_eq[String]("\x00\x01a\x00", encoded.trim(72, 76))
    h.assert_true(_WriteIndex(95)(snap._store(), one.id) is InvalidData)
    let exact = _WriteIndex(96)(snap._store(), one.id) as String ref
    h.assert_true(encoded == exact)
    let two = _Object(2, one.body + "100644 b\x00" + blob.id)?
    let pair = _DiffFixture(two, [])?._store()
    h.assert_true(_WriteIndex(159)(pair, two.id) is InvalidData)
    let both = _WriteIndex(160)(pair, two.id) as String ref
    h.assert_eq[USize](160, both.size())
    let nested = _Object(2, "40000 d\x00" + one.id + "40000 e\x00" + empty.id)?
    let missing = _DiffFixture(nested, [one])?
    h.assert_true(missing.index_bytes() is MissingObject)
    let full = _DiffFixture(nested, [one; empty])?
    let entries = _StagingIndex(full.index_bytes() as String)
      as Array[IndexEntry] val
    h.assert_eq[USize](1, entries.size())
    h.assert_eq[String]("d/a", entries(0)?.path)
    h.assert_eq[String]("100755", entries(0)?.mode)
    h.assert_eq[String](_Hex(blob.id), entries(0)?.id.hex)
    h.assert_eq[U8](0, entries(0)?.stage)
    let zero = _Hex.decode(_Names.zero())?
    let invalid = _Object(2, "100644 a\x00" + zero)?
    h.assert_true(_DiffFixture(invalid, [])?.index_bytes() is InvalidData)
    for n in [as USize: 2; 4094; 4095; 4096; 4097].values() do
      let path = recover val String.from_array(Array[U8].init('x', n)) end
      let tree = _Object(2, "100644 " + path + "\x00" + blob.id)?
      let result = _DiffFixture(tree, [])?.index_bytes()
      if n == 4097 then
        h.assert_true(result is InvalidData)
      else
        let data = result as String
        let rows = _StagingIndex(data) as Array[IndexEntry] val
        h.assert_eq[String](path, rows(0)?.path)
        if n == 2 then h.assert_eq[USize](104, data.size()) end
      end
    end
