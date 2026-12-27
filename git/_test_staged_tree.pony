use "pony_test"

class \nodoc\ iso _TestStagedTree is UnitTest
  fun name(): String => "git/staged-tree"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "some file")?
    let id = ObjectId._create(blob.id)
    let a = IndexEntry._create("a", "100644", id, 0, 0)
    let before = IndexEntry._create("a.", "100644", id, 0, 0)
    let child = IndexEntry._create("a/b", "100755", id, 0, 0)
    let after = IndexEntry._create("a0", "120000", id, 0, 0)
    let future = IndexEntry._create("new/file", "100644", id, 0, 0x2000)
    let items: Array[IndexEntry] val = [before; child; after; future]
    let sub = _Object(2, "100755 b\x00" + blob.id)?
    let body: String =
      "100644 a.\x00" + blob.id + "40000 a\x00" + sub.id +
      "120000 a0\x00" + blob.id
    let root = _Object(2, body)?
    let exact = _StagedTree(items, 2)() as ObjectId
    h.assert_eq[String](_Hex(root.id), exact.hex)
    h.assert_true(_StagedTree(items, 1)() is InvalidData)
    h.assert_true(_StagedTree([a; before; child])() is InvalidData)
    let empty = _StagedTree([future], 1)() as ObjectId
    h.assert_eq[String](_Hex(_Object(2, "")?.id), empty.hex)
    let sibling = IndexEntry._create("c/b", "100755", id, 0, 0)
    let pair: Array[IndexEntry] val = [child; sibling]
    h.assert_true(_StagedTree(pair, 2)() is InvalidData)
    let twins = _StagedTree(pair, 3)() as ObjectId
    let both = _Object(2, "40000 a\x00" + sub.id + "40000 c\x00" + sub.id)?
    h.assert_eq[String](_Hex(both.id), twins.hex)
