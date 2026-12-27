use "collections"
use "pony_test"

class \nodoc\ iso _TestSnapshotPack is UnitTest
  fun name(): String => "git/snapshot-pack"

  fun apply(h: TestHelper) ? =>
    _selection(h)?
    _limits(h)?
    _edges(h)?
    _deep(h)?

  fun _selection(h: TestHelper) ? =>
    let file = _Object(3, "\x00run")?
    let link = _Object(3, "a/run")?
    let empty = _Object(2, "")?
    let parent = _Fixture.commit(empty, [], "old")?
    let module = _Fixture.commit(empty, [], "module")?
    let other = _Object(2, "malformed")?
    let child = _Object(2, "100755 run\x00" + file.id)?
    let body: String =
      "40000 a\x00" + child.id + "40000 b\x00" + child.id +
      "40000 empty\x00" + empty.id + "120000 link\x00" + link.id +
      "160000 module\x00" + module.id + "100644 raw\x00" + file.id
    let root = _Object(2, body)?
    let commit = _Fixture.commit(root, [parent], "tip")?
    let inner = _Object(4, "object " + _Hex(commit.id) + "\n")?
    let outer = _Object(4, "object " + _Hex(inner.id) + "\n")?
    let all: Array[_Object] val =
      recover val
        [ file; link; child; empty; root; commit; inner; outer
          parent; module; other ]
      end
    let input = ReadPack(_WritePack(all)?, _Hex(outer.id)) as Snapshot
    let bytes = input.pack_bytes() as String
    let copy = ReadPack(bytes, _Hex(commit.id)) as Snapshot
    h.assert_true(input.tip != copy.tip)
    h.assert_true(input.commit == copy.tip)
    h.assert_eq[String]("", copy.name)
    for path in ["a/run"; "b/run"; "raw"].values() do
      h.assert_eq[String](file.body, copy.file(path) as String)
    end
    let expected = [file; link; child; empty; root; commit]
    h.assert_eq[USize](expected.size(), copy._store().size())
    for obj in expected.values() do
      let id = ObjectId._create(obj.id)
      let actual = copy.read_object(id) as GitObject
      h.assert_eq[String](obj.body, actual.body)
      h.assert_eq[U8](obj.kind, _KindCode(actual.kind))
    end
    for obj in [inner; outer; parent; module; other].values() do
      let id = ObjectId._create(obj.id)
      h.assert_true(copy.read_object(id) is MissingObject)
      h.assert_true((input.read_object(id) as GitObject).id == id)
    end
    // Six root entries and one listing of the shared tree.
    h.assert_eq[USize](bytes.size(), (_SnapshotPack(input, 7) as String).size())
    h.assert_true(_SnapshotPack(input, 6) is InvalidData)

  fun _limits(h: TestHelper) ? =>
    let root = _Object(2, "")?
    let commit = _Object(1, "tree " + _Hex(root.id) + "\n")?
    let view = _Fixture.snapshot(commit, recover val [commit; root] end)?
    let size = (view.pack_bytes() as String).size()
    let exact = _SnapshotPack(view, 0, 2, size) as String
    let copy = ReadPack(exact, view.commit.hex) as Snapshot
    h.assert_eq[USize](2, copy._store().size())
    h.assert_true(_SnapshotPack(view, 0, 1, size) is InvalidData)
    h.assert_true(_SnapshotPack(view, 0, 2, size - 1) is InvalidData)

  fun _edges(h: TestHelper) ? =>
    let blob = _Object(3, "x")?
    let empty = _Object(2, "")?
    let bad = _Object(2, "broken")?
    for mode in ["100644"; "100755"; "120000"; "40000"].values() do
      for raw in [blob.id; _Names.raw_zero()].values() do
        let data: String = mode + " x\x00" + raw
        h.assert_true(_export(data, empty)? is MissingObject)
      end
      let wrong = if mode == "40000" then blob else empty end
      let body: String = mode + " x\x00" + wrong.id
      h.assert_true(_export(body, wrong)? is InvalidData)
    end
    h.assert_true(_export("40000 x\x00" + bad.id, bad)? is InvalidData)
    for obj in [blob; empty].values() do
      for pair in [("100644", "40000"); ("40000", "100644")].values() do
        let data: String =
          pair._1 + " a\x00" + obj.id + pair._2 + " b\x00" + obj.id
        h.assert_true(_export(data, obj)? is InvalidData)
      end
    end
    for raw in [blob.id; _Names.raw_zero()].values() do
      let body: String = "160000 x\x00" + raw
      let root = _Object(2, body)?
      let tip = _Fixture.commit(root, [], "edge")?
      let pack = _export(body, empty)? as String
      let copy = ReadPack(pack, _Hex(tip.id)) as Snapshot
      h.assert_eq[USize](2, copy._store().size())
      let stored = copy.read_object(ObjectId._create(root.id)) as GitObject
      h.assert_eq[String](body, stored.body)
    end

  fun _export(body: String, extra: _Object): (String | GitError) ? =>
    let root = _Object(2, body)?
    let tip = _Fixture.commit(root, [], "edge")?
    let items: Array[_Object] val = recover val [root; tip; extra] end
    _Fixture.snapshot(tip, items)?.pack_bytes()

  fun _deep(h: TestHelper) ? =>
    // Expanding paths would visit more than 100,000 directories.
    let items = recover iso Array[_Object] end
    var root = _Object(2, "")?
    items.push(root)
    for i in Range[USize].till(0, 65) do
      let data: String = "40000 a\x00" + root.id + "40000 b\x00" + root.id
      root = _Object(2, data)?
      items.push(root)
    end
    let tip = _Fixture.commit(root, [], "deep")?
    items.push(tip)
    let view = _Fixture.snapshot(tip, consume items)?
    let repo = ReadPack.repository(view.pack_bytes() as String) as Repository
    h.assert_eq[USize](67, repo.object_ids().size())
