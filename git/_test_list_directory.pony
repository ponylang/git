use "pony_test"

class \nodoc\ iso _TestListDirectory is UnitTest
  fun name(): String => "git/list-directory"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "unavailable")?
    let leaf = _Object(2, "100755 run\x00" + blob.id)?
    let empty = _Object(2, "")?
    let dir = _Object(2, "40000 sub\x00" + leaf.id)?
    let root =
      _Object(2, "40000 dir\x00" + dir.id + "40000 empty\x00" + empty.id)?
    let tip = _Fixture.commit(root, [], "tree")?
    let view =
      _Fixture.snapshot(tip, recover val [tip; root; dir; leaf; empty] end)?
    let store = view._store()
    let names = _Read.list_directory(store, root.id, "", 2) as Array[Entry] val
    h.assert_eq[USize](2, names.size())
    h.assert_eq[String]("dir", names(0)?.name)
    h.assert_eq[String]("40000", names(0)?.mode)
    h.assert_true(_Read.list_directory(store, root.id, "", 1) is InvalidData)
    let none =
      _Read.list_directory(store, root.id, "empty", 2) as Array[Entry] val
    h.assert_eq[USize](0, none.size())
    let path = "dir/sub"
    let list = _Read.list_directory(store, root.id, path, 4) as Array[Entry] val
    h.assert_eq[USize](1, list.size())
    h.assert_eq[String]("run", list(0)?.name)
    h.assert_eq[String]("100755", list(0)?.mode)
    h.assert_true(list(0)?.id == ObjectId._create(blob.id))
    h.assert_true(_Read.list_directory(store, root.id, path, 3) is InvalidData)
    h.assert_true(_Read.list_directory(store, root.id, path, 2) is InvalidData)
    h.assert_true(_Read.list_directory(store, root.id, "a", 2) is MissingPath)
    h.assert_true(
      _Read.list_directory(store, root.id, "dir/sub/run", 4) is InvalidRequest)
