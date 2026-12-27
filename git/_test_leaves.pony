use "pony_test"

class \nodoc\ iso _TestLeaves is UnitTest
  fun name(): String => "git/leaves"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "absent")?
    let zero = _Hex.decode(_Names.zero())?
    let child = _Object(2, "100755 run\x00" + blob.id)?
    let empty = _Object(2, "")?
    let body: String =
      "100644 a.txt\x00" + blob.id + "40000 a\x00" + child.id +
      "40000 b\x00" + child.id + "40000 empty\x00" + empty.id +
      "120000 link\x00" + blob.id + "160000 module\x00" + zero
    let root = _Object(2, body)?
    let tip = _Fixture.commit(root, [], "list")?
    let items: Array[_Object] val = recover val [tip; root; child; empty] end
    let snap = _Fixture.snapshot(tip, items)?
    let leaves = snap.leaves() as Array[TreeLeaf] val
    h.assert_eq[USize](5, leaves.size())
    _check(h, leaves(0)?, "a.txt", "a.txt", "100644", blob.id)
    _check(h, leaves(1)?, "a/run", "run", "100755", blob.id)
    _check(h, leaves(2)?, "b/run", "run", "100755", blob.id)
    _check(h, leaves(3)?, "link", "link", "120000", blob.id)
    _check(h, leaves(4)?, "module", "module", "160000", zero)

    let incomplete = _Fixture.snapshot(tip, recover val [tip; root] end)?
    h.assert_true(incomplete.leaves() is MissingObject)
    let bad = _Object(2, "malformed")?
    let head = _Fixture.commit(bad, [], "bad")?
    let invalid = _Fixture.snapshot(head, recover val [head; bad] end)?
    h.assert_true(invalid.leaves() is InvalidData)
    let exact = _Fixture.nested(blob, "f", 64)?.leaves() as Array[TreeLeaf] val
    h.assert_eq[USize](1, exact.size())
    h.assert_eq[String](("a/" * 63) + "f", exact(0)?.path)
    h.assert_true(_Fixture.nested(blob, "f", 65)?.leaves() is InvalidData)

  fun _check(
    h: TestHelper,
    item: TreeLeaf,
    path: String,
    basename: String,
    mode: String,
    id: String)
  =>
    h.assert_eq[String](path, item.path)
    h.assert_eq[String](basename, item.entry.name)
    h.assert_eq[String](mode, item.entry.mode)
    h.assert_eq[String](_Hex(id), item.entry.id.hex)
