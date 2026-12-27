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
    let staged = _StagedTree(pair, 3).build() as StagedTree
    h.assert_eq[USize](2, staged.objects.size())
    h.assert_eq[String](both.body, staged.root.body)
    h.assert_true(staged.root.id == twins)
    for obj in staged.objects.values() do
      if obj.id == twins then h.assert_true(obj is staged.root)
      else h.assert_eq[String](sub.body, obj.body)
      end
    end
    h.assert_true(_StagedTree(pair, 2).build() is InvalidData)
    h.assert_true(_StagedTree(items, 1).build() is InvalidData)
    let conflict: Array[IndexEntry] val = [a; before; child]
    h.assert_true(_StagedTree(conflict).build() is InvalidData)
    let prior = IndexEntry._create("0/file", "100644", id, 0, 0)
    let late: Array[IndexEntry] val = [prior; a; before; child]
    h.assert_true(_StagedTree(late).build() is InvalidData)
    h.assert_true(_StagedTree(late)() is InvalidData)
    let no_files: Array[IndexEntry] val = []
    let ignored: Array[IndexEntry] val = [future]
    for selection in [no_files; ignored].values() do
      let one = _StagedTree(selection, 1).build() as StagedTree
      h.assert_eq[USize](1, one.objects.size())
      h.assert_true(one.objects(0)? is one.root)
      h.assert_true(one.root.id == empty)
      h.assert_true(_StagedTree(selection, 0).build() is InvalidData)
      h.assert_true(_StagedTree(selection, 0)() is InvalidData)
    end
    let collector: _TreeCollector = _TreeCollector
    collector.add(root)?
    collector.add(root)?
    let other = GitObject._create(ObjectId._create(root.id), sub)?
    let inconsistent = _Object.from_git_object(other)?
    h.assert_true(try collector.add(inconsistent)?; false else true end)
    for mode in ["100644"; "100755"].values() do
      for changed in [true; false].values() do
        _closure(h, id, mode, changed)?
      end
    end

  fun _closure(h: TestHelper, file: ObjectId, mode: String, changed: Bool) ? =>
    let alt =
      if changed then ObjectId.from_body(BlobKind, "other")?
      else file
      end
    let items: Array[IndexEntry] val =
      [ IndexEntry._create("a/sub/x", "100644", file, 0, 0)
        IndexEntry._create("b/sub/x", "100644", file, 0, 0)
        IndexEntry._create("b/y", "100644", file, 0, 0)
        IndexEntry._create("c/sub/x", "100644", file, 0, 0)
        IndexEntry._create("d/x", mode, alt, 0, 0)
        IndexEntry._create("module", "160000", file, 0, 0)
        IndexEntry._create("new/intent", "100644", file, 0, 0x2000) ]
    let staged = _StagedTree(items).build() as StagedTree
    h.assert_true(staged.root.id == (_StagedTree(items)() as ObjectId))
    // The root, a and c together, b, and sub. Only d can differ from sub.
    let distinct: USize = if changed or (mode != "100644") then 5 else 4 end
    h.assert_eq[USize](distinct, staged.objects.size())
    var roots: USize = 0
    for obj in staged.objects.values() do
      if obj is staged.root then roots = roots + 1 end
      h.assert_true(obj.kind is TreeKind)
      h.assert_true(ObjectId.from_body(TreeKind, obj.body)? == obj.id)
    end
    h.assert_eq[USize](1, roots)
    let repo = OpenRepository.from_objects(staged.objects) as Repository
    let rows = repo.diff_trees(None, staged.root.id) as Array[TreeChange] val
    h.assert_eq[USize](6, rows.size())
    for (i, row) in rows.pairs() do
      let item = items(i)?
      let entry = row.after as Entry
      h.assert_true(row.before is None)
      h.assert_eq[String](item.path, row.path)
      h.assert_eq[String](item.mode, entry.mode)
      h.assert_true(item.id == entry.id)
    end
