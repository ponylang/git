use "collections"
use "pony_test"

class \nodoc\ iso _TestIndexPack is UnitTest
  fun name(): String => "git/index-pack"

  fun apply(h: TestHelper) ? =>
    h.assert_true(_Index.check_size(_Budget.encoded) is None)
    _roundtrip(h, [])?
    _roundtrip(h, [_Object(3, "")?])?
    let objects = Array[_Object]
    let lengths = [as USize: 15; 16; 2047; 2048]
    for i in Range[USize].till(0, 257) do
      let size = lengths(i % 4)?
      let data = recover iso Array[U8].init(i.u8(), size) end
      data(0)? = (i >> 8).u8()
      objects.push(_Object(3, String.from_array(consume data))?)
    end
    _roundtrip(h, objects)?
    _roundtrip(h, [_Object(1, "unparsed")?])?
    _invalid(h)?

  fun _roundtrip(h: TestHelper, objects: Array[_Object] box) ? =>
    let body = _WritePack.header(objects.size())
    let encoder: _Deflate = _Deflate
    let starts = Array[USize]
    for obj in objects.values() do
      starts.push(body.size())
      _WritePack.append(body, encoder, obj)?
    end
    starts.push(body.size())
    let trailer = _Sha1(body)?
    let pack: String = recover val body.clone() .> append(trailer) end
    let result = IndexPack(pack) as PackIndex
    let hex = _Hex(trailer)
    h.assert_eq[String]("pack-" + hex, result.basename)
    h.assert_eq[USize](1072 + (28 * objects.size()), result.bytes.size())
    let index =
      _Index(result.bytes, pack.trim(0, 12), trailer, pack.size(), hex)
        as _PackIndex
    if objects.size() == 0 then
      h.assert_true(index.find(_Object(3, "")?.id)? is None)
    end
    let crc = _Crc32
    for (i, obj) in objects.pairs() do
      let pos = starts(i)?
      let stop = starts(i + 1)?
      h.assert_eq[USize](pos, index.find(obj.id)? as USize)
      (let size, let id, let check) = index.record(pos)?
      h.assert_eq[USize](stop - pos, size)
      h.assert_eq[String](obj.id, id)
      h.assert_eq[U32](crc(pack.trim(pos, stop))?, check)
    end

  fun _invalid(h: TestHelper) ? =>
    let full: String = "3" + _Zlib.store("abc")
    let base = _Object(3, "abc")?
    let bad: String = "s" + base.id + _Zlib.store("\x03\x01\x00")
    let opcode: String = "u" + base.id + _Zlib.store(_Hex.decode("0301016100")?)
    let header: String = _Hex.decode("5041434b0000000200000001")?
    let two: String = _Hex.decode("5041434b0000000200000002")?
    let version: String = _Hex.decode("5041434b0000000300000001")?
    let delta = _Zlib.store(_Hex.decode("030490030164")?)
    let unresolved: String = "v" + base.id + delta
    let ofs: String = "f\x01" + delta
    for bytes in
      [ as String: version + full; header + full + "x"; two + full + full
        header + unresolved; two + full + ofs; two + full + bad
        two + full + opcode ].values()
    do
      h.assert_true(IndexPack(bytes + _Sha1(bytes)?) is InvalidData)
    end
    let empty = _WritePack([])?
    h.assert_true(IndexPack(empty.trim(0, 31)) is InvalidData)
    h.assert_true(IndexPack(empty.trim(0, 31) + "x") is InvalidData)
