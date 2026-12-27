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
