use "pony_test"

class \nodoc\ iso _TestStagedDiff is UnitTest
  fun name(): String => "git/staged-diff"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "x")?
    let id = ObjectId._create(blob.id)
    let sub = _Object(2, "100644 x\x00" + blob.id)?
    let root = _Object(2, "40000 a\x00" + sub.id + "120000 z\x00" + blob.id)?
    let snap = _DiffFixture(root, [sub])?
    let base = (snap._store(), root.id)
    let items: Array[IndexEntry] val =
      [ IndexEntry._create("a.c", "100644", id, 0, 0)
        IndexEntry._create("a/x", "100755", id, 0, 0)
        IndexEntry._create("b", "100644", id, 0, 0x2000)
        IndexEntry._create("z", "160000", id, 0, 0) ]
    let bytes = root.body.size() + sub.body.size()
    let rows = _StagedDiff(items, bytes, 3, 5)(base) as Array[TreeChange]
    h.assert_eq[USize](3, rows.size())
    h.assert_eq[String]("a.c", rows(0)?.path)
    h.assert_true(rows(0)?.before is None)
    h.assert_eq[String]("a.c", (rows(0)?.after as Entry).name)
    h.assert_eq[String]("a/x", rows(1)?.path)
    h.assert_eq[String]("x", (rows(1)?.after as Entry).name)
    h.assert_eq[String]("100644", (rows(1)?.before as Entry).mode)
    h.assert_eq[String]("100755", (rows(1)?.after as Entry).mode)
    h.assert_eq[String]("120000", (rows(2)?.before as Entry).mode)
    h.assert_eq[String]("160000", (rows(2)?.after as Entry).mode)
    h.assert_true(_StagedDiff(items, bytes - 1)(base) is InvalidData)
    h.assert_true(_StagedDiff(items, bytes, 2)(base) is InvalidData)
    h.assert_true(_StagedDiff(items, bytes, 3, 4)(base) is InvalidData)
    let more: Array[IndexEntry] val =
      [ IndexEntry._create("a.c", "100644", id, 0, 0x2000)
        IndexEntry._create("a/x", "100644", id, 0, 0x2000)
        IndexEntry._create("b/c/d", "100644", id, 0, 0) ]
    let mixed = _StagedDiff(more)(base) as Array[TreeChange]
    let moves = ExactRenames(mixed) as Array[(TreeChange | ExactRename)] val
    h.assert_eq[USize](2, moves.size())
    let move = moves(0)? as ExactRename
    h.assert_is[TreeChange](mixed(0)?, move.deletion)
    h.assert_is[TreeChange](mixed(1)?, move.addition)
    h.assert_is[TreeChange](mixed(2)?, moves(1)? as TreeChange)
    h.assert_eq[USize](3, mixed.size())
    h.assert_eq[String]("a/x", mixed(0)?.path)
    h.assert_true(mixed(0)?.after is None)
    h.assert_eq[String]("b/c/d", mixed(1)?.path)
    h.assert_eq[String]("d", (mixed(1)?.after as Entry).name)
    let partial = _DiffFixture(root, [])?
    let missing = (partial._store(), root.id)
    h.assert_true(_StagedDiff(items)(missing) is MissingObject)
    let deleted = _StagedDiff([])(base) as Array[TreeChange]
    h.assert_eq[USize](2, deleted.size())
    h.assert_true(deleted(0)?.after is None)
    h.assert_eq[String]("a/x", deleted(0)?.path)
