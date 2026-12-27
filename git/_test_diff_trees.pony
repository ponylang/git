use "collections"
use "pony_test"

primitive \nodoc\ _DiffFixture
  fun apply(root: _Object, children: Array[_Object] box): Snapshot ? =>
    let items = recover iso Array[_Object] end
    for child in children.values() do items.push(child) end
    let tip = _Fixture.commit(root, [], "compare")?
    items.push(root)
    items.push(tip)
    _Fixture.snapshot(tip, consume items)?

class \nodoc\ iso _TestDiffTrees is UnitTest
  fun name(): String => "git/diff-trees"

  fun apply(h: TestHelper) ? =>
    let x = _Object(3, "x")?
    let y = _Object(3, "y")?
    let nested = _Object(2, "100644 b\x00" + x.id)?
    let edited = _Object(2, "100644 b\x00" + y.id)?
    let shared: String = "40000 omitted\x00" + y.id
    let a =
      _Object(
        2,
        "100644 a\x00" + x.id + "100644 a.c\x00" + x.id +
          "120000 link\x00" + x.id + shared + "40000 z\x00" + nested.id)?
    let b =
      _Object(
        2,
        "100755 a.c\x00" + x.id + "40000 a\x00" + nested.id +
          "160000 link\x00" + y.id + shared + "40000 z\x00" + edited.id)?
    let base = _DiffFixture(a, [nested])?
    let tip = _DiffFixture(b, [nested; edited])?
    let rows = DiffTrees(base, tip) as Array[TreeChange] val
    let reverse = DiffTrees(tip, base) as Array[TreeChange] val
    let paths = ["a"; "a.c"; "a/b"; "link"; "z/b"]
    h.assert_eq[USize](paths.size(), rows.size())
    h.assert_eq[USize](paths.size(), reverse.size())
    for (i, path) in paths.pairs() do
      h.assert_eq[String](path, rows(i)?.path)
      h.assert_eq[String](path, reverse(i)?.path)
      _equal(h, rows(i)?.before, reverse(i)?.after)?
      _equal(h, rows(i)?.after, reverse(i)?.before)?
    end
    h.assert_true(rows(0)?.after is None)
    h.assert_eq[String]("a", (rows(0)?.before as Entry).name)
    h.assert_eq[String]("100644", (rows(1)?.before as Entry).mode)
    h.assert_eq[String]("100755", (rows(1)?.after as Entry).mode)
    h.assert_true(rows(2)?.before is None)
    h.assert_eq[String]("b", (rows(2)?.after as Entry).name)
    h.assert_eq[String](_Hex(x.id), (rows(3)?.before as Entry).id.hex)
    h.assert_eq[String](_Hex(y.id), (rows(3)?.after as Entry).id.hex)
    h.assert_eq[String](_Hex(x.id), (rows(4)?.before as Entry).id.hex)
    h.assert_eq[String](_Hex(y.id), (rows(4)?.after as Entry).id.hex)
    let partial = _DiffFixture(b, [])?
    h.assert_true(DiffTrees(base, partial) is MissingObject)
    h.assert_true(DiffTrees(partial, base) is MissingObject)
    let same = DiffTrees(partial, tip) as Array[TreeChange] val
    h.assert_eq[USize](0, same.size())
    let wrong = _Object(2, "40000 bad\x00" + x.id)?
    h.assert_true(DiffTrees(base, _DiffFixture(wrong, [x])?) is InvalidData)
    _repository(h, a, b, nested, edited, rows)?

  fun _repository(
    h: TestHelper,
    a: _Object,
    b: _Object,
    nested: _Object,
    edited: _Object,
    expected: Array[TreeChange] val)
    ?
  =>
    let old = _Fixture.commit(a, [], "first")?
    let fresh = _Fixture.commit(b, [old], "next")?
    let before =
      _Object(4, "object " + _Hex(old.id) + "\ntype commit\ntag v1\n\n")?
    let after =
      _Object(4, "object " + _Hex(fresh.id) + "\ntype commit\ntag v2\n\n")?
    let items: Array[_Object] val =
      recover val [old; fresh; before; after; a; b; nested; edited] end
    let repo = ReadPack.repository(_WritePack(items)?) as Repository
    let base = ObjectId._create(old.id)
    let tip = ObjectId._create(fresh.id)
    let first = ObjectId._create(before.id)
    let second = ObjectId._create(after.id)
    let rows = repo.diff(first, second) as Array[TreeChange] val
    let reverse = repo.diff(tip, base) as Array[TreeChange] val
    h.assert_eq[USize](expected.size(), rows.size())
    h.assert_eq[USize](expected.size(), reverse.size())
    for (i, change) in expected.pairs() do
      h.assert_eq[String](change.path, rows(i)?.path)
      h.assert_eq[String](change.path, reverse(i)?.path)
      _equal(h, change.before, rows(i)?.before)?
      _equal(h, change.after, rows(i)?.after)?
      _equal(h, change.before, reverse(i)?.after)?
      _equal(h, change.after, reverse(i)?.before)?
    end

    let missing = ObjectId._create(edited.id)
    let other = _Fixture.commit(a, [old], "same tree")?
    let broken = _Object(1, "bad")?
    let commits: Array[_Object] val =
      recover val [old; fresh; other; broken] end
    let history = ReadPack.repository(_WritePack(commits)?) as Repository
    let same = ObjectId._create(other.id)
    let empty = history.diff(base, same) as Array[TreeChange] val
    h.assert_eq[USize](0, empty.size())
    h.assert_true(history.diff(base, tip) is MissingObject)
    h.assert_true(history.diff(missing, base) is MissingObject)
    h.assert_true(history.diff(base, missing) is MissingObject)
    h.assert_true(history.diff(missing, missing) is MissingObject)
    let bad = ObjectId._create(broken.id)
    h.assert_true(history.diff(bad, missing) is InvalidData)
    h.assert_true(history.diff(base, bad) is InvalidData)
    let root = ObjectId._create(a.id)
    h.assert_true(repo.diff(root, tip) is Unsupported)
    h.assert_true(repo.diff(base, root) is Unsupported)
    let partial: Array[_Object] val = recover val [old; fresh; a; b; nested] end
    let gap = ReadPack.repository(_WritePack(partial)?) as Repository
    h.assert_true(gap.diff(base, tip) is MissingObject)
    h.assert_true(gap.diff(tip, base) is MissingObject)
    _roots(h)?

  fun _roots(h: TestHelper) ? =>
    let empty = _Object(2, "")?
    let folder = _Object(2, "40000 dir\x00" + empty.id)?
    let a = _Fixture.commit(empty, [], "a")?
    let b = _Fixture.commit(folder, [], "b")?
    let zero = _Object(1, "tree " + _Names.zero() + "\n\na")?
    let other = _Object(1, "tree " + _Names.zero() + "\n\nb")?
    let items = recover iso Array[_Object] end
    items .> push(empty) .> push(folder) .> push(a) .> push(b)
    items .> push(zero) .> push(other)
    var left = a
    var right = b
    for i in Range[USize].till(0, 32) do
      left = _Object(4, "object " + _Hex(left.id) + "\n")?
      right = _Object(4, "object " + _Hex(right.id) + "\n")?
      items .> push(left) .> push(right)
    end
    let extra = _Object(4, "object " + _Hex(left.id) + "\n")?
    items.push(extra)
    let repo = ReadPack.repository(_WritePack(consume items)?) as Repository
    let first = ObjectId._create(left.id)
    let second = ObjectId._create(right.id)
    let over = ObjectId._create(extra.id)
    let changes = repo.diff(first, second) as Array[TreeChange] val
    h.assert_eq[USize](0, changes.size())
    h.assert_true(repo.diff(over, second) is InvalidData)
    h.assert_true(repo.diff(second, over) is InvalidData)
    let x = ObjectId._create(zero.id)
    let y = ObjectId._create(other.id)
    let skipped = repo.diff(x, y) as Array[TreeChange] val
    h.assert_eq[USize](0, skipped.size())

  fun _equal(h: TestHelper, a: (Entry | None), b: (Entry | None)) ? =>
    match a
    | let item: Entry =>
      let other = b as Entry
      h.assert_true(item.id == other.id)
      h.assert_eq[String](item.mode, other.mode)
      h.assert_eq[String](item.name, other.name)
    else
      h.assert_true(b is None)
    end

class \nodoc\ iso _TestDiffLimits is UnitTest
  fun name(): String => "git/diff-limits"

  fun apply(h: TestHelper) ? =>
    let empty = _Object(2, "")?
    let base = _DiffFixture(empty, [])?
    let sub = _Object(2, "100644 x\x00" + empty.id)?
    let root = _Object(2, "40000 a\x00" + sub.id + "40000 b\x00" + sub.id)?
    let tip = _DiffFixture(root, [sub])?
    let bytes = root.body.size() + (2 * sub.body.size())
    for pair in [(base, tip); (tip, base)].values() do
      (let a, let b) = pair
      let left = a._tree_id()
      let right = b._tree_id()
      let exact = _TreeDiff(a._store(), b._store(), bytes, 4, 8)
      h.assert_eq[USize](2, (exact(left, right) as Array[TreeChange]).size())
      let small = _TreeDiff(a._store(), b._store(), bytes - 1)
      h.assert_true(small(left, right) is InvalidData)
      let few = _TreeDiff(a._store(), b._store(), bytes, 3)
      h.assert_true(few(left, right) is InvalidData)
      let short = _TreeDiff(a._store(), b._store(), bytes, 4, 7)
      h.assert_true(short(left, right) is InvalidData)
    end
    let other = _Object(2, "100644 y\x00" + empty.id)?
    let src = _DiffFixture(sub, [])?._store()
    let dst = _DiffFixture(other, [])?._store()
    let both = _TreeDiff(src, dst, sub.body.size(), 1, 2)
    let rows = both(sub.id, other.id) as Array[TreeChange]
    h.assert_eq[USize](2, rows.size())
    let one = _TreeDiff(src, dst, sub.body.size(), 1, 1)
    h.assert_true(one(sub.id, other.id) is InvalidData)

    let deep = _Fixture.nested(empty, "a", 64)?
    let removed = DiffTrees(deep, base) as Array[TreeChange] val
    h.assert_eq[USize](1, removed.size())
    h.assert_eq[String]("a".repeat_str(64, "/"), removed(0)?.path)
    h.assert_true(removed(0)?.after is None)
    h.assert_eq[String](_Hex(empty.id), (removed(0)?.before as Entry).id.hex)
    let deeper = _Fixture.nested(empty, "a", 65)?
    h.assert_true(DiffTrees(deeper, base) is InvalidData)
    let leaf: String = "a" * 4094
    let long = _Fixture.nested(empty, leaf, 2)?
    let added = DiffTrees(base, long) as Array[TreeChange] val
    h.assert_eq[USize](1, added.size())
    h.assert_eq[String]("a/" + leaf, added(0)?.path)
    h.assert_true(added(0)?.before is None)
    h.assert_eq[String](_Hex(empty.id), (added(0)?.after as Entry).id.hex)
    let longer = _Fixture.nested(empty, leaf + "a", 2)?
    h.assert_true(DiffTrees(base, longer) is InvalidData)
