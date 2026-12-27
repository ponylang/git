use "collections"
use "pony_test"

class \nodoc\ iso _TestWritePack is UnitTest
  fun name(): String => "git/write-pack"

  fun apply(h: TestHelper) ? =>
    _roundtrip(h, [])?
    let objects = Array[GitObject]
    for n in [as USize: 0; 1; 15; 16; 63; 64; 2047; 2048].values() do
      let data = String.from_array(recover val Array[U8].init(255, n) end)
      for kind in
        [as ObjectKind: TagKind; BlobKind; CommitKind; TreeKind].values()
      do
        objects.push(GitObject.from_body(kind, data)?)
      end
    end
    _roundtrip(h, objects)?
    let many = Array[GitObject]
    for i in Range[USize].till(0, 257) do
      many.push(GitObject.from_body(BlobKind, i.string())?)
    end
    _roundtrip(h, many)?
    let first = many(0)?
    h.assert_true(WritePack([first; first]) is InvalidRequest)
    many.push(GitObject.from_body(BlobKind, many(1)?.body)?)
    many.push(GitObject.from_body(BlobKind, "last")?)
    h.assert_true(WritePack(many) is InvalidRequest)
    many.pop()?
    many.pop()?
    _roundtrip(h, many)?
    _limits(h)?

  fun _roundtrip(h: TestHelper, objects: Array[GitObject] box) ? =>
    let pack = WritePack(objects) as String
    h.assert_true(IndexPack(pack) isnt InvalidData)
    let repo = ReadPack.repository(pack) as Repository
    h.assert_eq[USize](objects.size(), repo.object_ids().size())
    let cursor = _Cursor(pack)
    cursor.pos = 12
    let budget: _Budget = _Budget
    for obj in objects.values() do
      let record = _PackEntry(cursor, cursor.pos, budget)? as _Object
      h.assert_eq[String](obj.id.hex, _Hex(record.id))
      let found = repo.read_object(obj.id) as GitObject
      h.assert_true(found.kind is obj.kind)
      h.assert_eq[String](obj.body, found.body)
    end
    h.assert_eq[USize](pack.size(), cursor.pos + 20)

  fun _limits(h: TestHelper) ? =>
    let empty = WritePack._write([], 0, 0, 32, 0) as String
    h.assert_eq[USize](32, empty.size())
    h.assert_true(WritePack._write([] where encoded = 31) is InvalidData)
    h.assert_true(WritePack._write([] where encoded = 0) is InvalidData)
    let small = GitObject.from_body(BlobKind, "a")?
    let large = GitObject.from_body(BlobKind, _Encoded.records(16384))?
    let repeated = GitObject.from_body(BlobKind, "x" * 65536)?
    _bounds(h, [large; small], 3)?
    _bounds(h, [small; repeated], 2)?
    _bounds(h, [repeated], 1)?

  fun _bounds(h: TestHelper, objects: Array[GitObject] val, blocks: USize) ? =>
    let pack = WritePack(objects) as String
    h.assert_eq[USize](blocks, _StoredPack.read(pack)?.blocks)
    let n = objects.size()
    var size: USize = 0
    for obj in objects.values() do size = size + obj.body.size() end
    let limit = pack.size()
    let exact = WritePack._write(objects, n, size, limit, blocks) as String
    let read = _Pack(_Budget(size, limit, n, blocks)).read(exact)?
    h.assert_eq[USize](n, read.size())
    h.assert_true(WritePack._write(objects, n - 1) is InvalidRequest)
    h.assert_true(WritePack._write(objects, n, size - 1) is InvalidData)
    h.assert_true(WritePack._write(objects, n, size, limit - 1) is InvalidData)
    h.assert_true(
      WritePack._write(objects, n, size, limit, blocks - 1) is InvalidData)
