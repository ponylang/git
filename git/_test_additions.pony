use "collections"
use "pony_test"

primitive \nodoc\ _Added
  fun paths(
    h: TestHelper,
    result: (Array[Addition] val | GitError),
    expected: Array[String] box)
    ?
  =>
    let actual = result as Array[Addition] val
    h.assert_eq[USize](expected.size(), actual.size())
    for (i, path) in expected.pairs() do
      h.assert_eq[String](path, actual(i)?.path)
    end

class \nodoc\ iso _TestAdditions is UnitTest
  fun name(): String => "git/additions"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "present")?
    let absent = _Object(3, "absent")?
    let child = _Object(2, "100755 x\x00" + blob.id)?
    let raw: String = recover val String .> append("raw\n") .> push(255) end
    let body: String =
      "100644 a.md\x00" + absent.id + "40000 a\x00" + child.id +
        "120000 a0\x00" + blob.id + "160000 " + raw + "\x00" + absent.id
    let root = _Object(2, body)?
    let tip = _Fixture.commit(root, [], "parent " + _Hex(absent.id))?
    let view = _Fixture.snapshot(tip, recover val [blob; child; root; tip] end)?
    let expected: Array[String] = ["a.md"; "a/x"; "a0"; raw]
    _Added.paths(h, view.additions(), expected)?
    _Added.paths(h, view.additions(""), expected)?
    _Added.paths(h, view.additions("a"), ["a/x"])?
    _Added.paths(h, view.additions("a.md"), [])?
    _Added.paths(h, view.additions("a/missing"), [])?
    _Added.paths(h, view.additions("a0/missing"), [])?
    let added = view.additions() as Array[Addition] val
    let modes = ["100644"; "100755"; "120000"; "160000"]
    let ids = [absent; blob; blob; absent]
    let names = ["a.md"; "x"; "a0"; raw]
    for (i, item) in added.pairs() do
      h.assert_eq[String](modes(i)?, item.entry.mode)
      h.assert_eq[String](names(i)?, item.entry.name)
      h.assert_eq[String](_Hex(ids(i)?.id), item.entry.id.hex)
    end
    h.assert_eq[String]("present", view.blob(added(1)?.entry) as String)
    h.assert_true(view.blob(added(0)?.entry) is MissingObject)
    for i in [as USize: 2; 3].values() do
      h.assert_true(view.blob(added(i)?.entry) is InvalidRequest)
    end

class \nodoc\ iso _TestAdditionKinds is UnitTest
  fun name(): String => "git/addition-kinds"

  fun apply(h: TestHelper) ? =>
    let a = _Object(3, "a")?
    let b = _Object(3, "b")?
    let child = _Object(2, "100644 x\x00" + b.id)?
    let kinds = [""; "40000"; "100644"; "100755"; "120000"; "160000"]
    for old in kinds.values() do
      for fresh in kinds.values() do
        let before = _root(old, a, child)?
        let after = _root(fresh, if old == fresh then b else a end, child)?
        let base = _Fixture.commit(before, [], "base")?
        let tip = _Fixture.commit(after, [base], "tip")?
        let objects =
          recover val
            let items = [child; before; base; tip]
            if before.id != after.id then items.push(after) end
            items
          end
        let view = _Fixture.snapshot(tip, objects)?
        let expected = Array[String]
        for path in _leaves(fresh).values() do
          if not _leaves(old).contains(path) then expected.push(path) end
        end
        _Added.paths(h, view.additions(), expected)?
        if fresh == "40000" then
          _Added.paths(h, view.additions("d"), expected)?
        else
          _Added.paths(h, view.additions("d"), [])?
        end
        if expected.size() > 0 then
          let added = view.additions() as Array[Addition] val
          let entry = added(0)?.entry
          if fresh == "40000" then
            h.assert_eq[String]("x", entry.name)
            h.assert_eq[String](_Hex(b.id), entry.id.hex)
          else
            h.assert_eq[String](fresh, entry.mode)
            h.assert_eq[String](_Hex(a.id), entry.id.hex)
          end
        end
      end
    end

  fun _leaves(mode: String): Array[String] val =>
    match mode
    | "" => []
    | "40000" => ["d/x"]
    else ["d"]
    end

  fun _root(mode: String, file: _Object, dir: _Object): _Object ? =>
    if mode == "" then return _Object(2, "")? end
    let id = if mode == "40000" then dir.id else file.id end
    _Object(2, mode + " d\x00" + id)?

class \nodoc\ iso _TestAdditionHistory is UnitTest
  fun name(): String => "git/addition-history"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "note")?
    let empty = _Object(2, "")?
    let root = _Object(2, "100644 new\x00" + blob.id)?
    let initial = _Fixture.commit(empty, [], "initial")?
    let first = _Fixture.commit(empty, [initial], "first")?
    let other = _Fixture.commit(root, [initial], "other")?
    let tip = _Fixture.commit(root, [first; other], "merge")?
    let tagged = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let objects: Array[_Object] val = [root; empty; first; tip; tagged]
    let pack = _WritePack(objects)?
    for obj in [tip; tagged].values() do
      let detached = ReadPack(pack, _Hex(obj.id)) as Snapshot
      _Added.paths(h, detached.additions(), ["new"])?
    end
    let missing = _Fixture.snapshot(tip, recover val [tip; root; other] end)?
    h.assert_true(missing.additions() is MissingObject)
    h.assert_true(missing.additions("absent") is MissingObject)
    for bad in
      [ as String: "."; ".."; ".GiT"; "a//x"; "/a"; "b/"; "x/./y"; "a\x00"
        "a".repeat_str(65, "/"); "a" * 4097
      ].values()
    do
      h.assert_true(missing.additions(bad) is InvalidRequest)
    end
    let no_tree = _Fixture.snapshot(tip, recover val [tip; root; first] end)?
    h.assert_true(no_tree.additions() is MissingObject)
    let header: String = "tree " + _Hex(root.id) + "\nparent "
    for bad in
      [ as String: "a\n"; ("x" * 40) + "\n"; _Hex(first.id) ].values()
    do
      let obj = _Object(1, header + bad)?
      let view = _Fixture.snapshot(obj, recover val [obj; root; first] end)?
      h.assert_true(view.additions() is InvalidData)
    end
    let later = _Object(1, header + _Hex(first.id) + "\nparent bad\n")?
    let subset: Array[_Object] val = [later; root; empty; first]
    let skip = _Fixture.snapshot(later, subset)?
    _Added.paths(h, skip.additions(), ["new"])?

    let malformed = _Object(1, "tree bad\n")?
    let wrong = _Fixture.commit(blob, [], "wrong kind")?
    for bad in [blob; root; tagged; malformed; wrong].values() do
      let obj = _Fixture.commit(root, [bad], "bad parent")?
      let list =
        recover val
          let items = [obj; root; blob; tagged; tip]
          if bad.kind == 1 then items.push(bad) end
          items
        end
      let view = _Fixture.snapshot(obj, list)?
      h.assert_true(view.additions() is InvalidData)
    end

class \nodoc\ iso _TestAdditionSelection is UnitTest
  fun name(): String => "git/addition-selection"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "text")?
    let sub = _Object(2, "100644 leaf\x00" + file.id)?
    let dir = _Object(2, "40000 sub\x00" + sub.id + "40000 sub0\x00" + file.id)?
    let shared = _Object(2, "100644 skipped\x00" + file.id)?
    let before =
      _Object(2, "40000 a\x00" + shared.id + "100644 d\x00" + file.id)?
    let after = _Object(2, "40000 a\x00" + shared.id + "40000 d\x00" + dir.id)?
    let parent = _Fixture.commit(before, [], "before")?
    let tip = _Fixture.commit(after, [parent], "after")?
    let all: Array[_Object] val = [before; after; parent; tip; dir; sub]
    let view = _Fixture.snapshot(tip, all)?
    _Added.paths(h, view.additions("a"), [])?
    _Added.paths(h, view.additions("d/sub"), ["d/sub/leaf"])?
    h.assert_true(view.additions() is MissingObject)
    let corrupt: Array[_Object] val =
      [before; after; parent; tip; dir; sub; file]
    h.assert_true(_Fixture.snapshot(tip, corrupt)?.additions() is InvalidData)
    let bad = _Object(2, "40000 d\x00" + dir.id + "broken")?
    let broken = _Fixture.commit(bad, [], "bad")?
    let items: Array[_Object] val = [broken; bad; dir; sub]
    let invalid = _Fixture.snapshot(broken, items)?
    h.assert_true(invalid.additions("d/sub") is InvalidData)
    let expanded = _Object(2, sub.body + "100644 new\x00" + file.id)?
    let fresh = _Object(2, "40000 d\x00" + expanded.id)?
    let malformed = _Object(2, "bad")?
    for tree in [sub; malformed; file].values() do
      let old = _Object(2, "40000 d\x00" + tree.id)?
      let base = _Fixture.commit(old, [], "base")?
      let latest = _Fixture.commit(fresh, [base], "latest")?
      let contents: Array[_Object] val = [base; latest; old; fresh; expanded]
      let partial' = _Fixture.snapshot(latest, contents)?
      h.assert_true(partial'.additions("d") is MissingObject)
      let data: Array[_Object] val = [base; latest; old; fresh; expanded; tree]
      let restored = _Fixture.snapshot(latest, data)?
      if tree is sub then
        _Added.paths(h, restored.additions("d"), ["d/new"])?
      else
        h.assert_true(restored.additions("d") is InvalidData)
      end
    end

class \nodoc\ iso _TestAdditionBudgets is UnitTest
  fun name(): String => "git/addition-budgets"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "blob")?
    let x: String = "100644 x\x00" + file.id
    let y: String = "100644 y\x00" + file.id
    let left = _Object(2, x)?
    let right = _Object(2, y)?
    let both = _Object(2, x + y)?
    let pair = _pair(left, right)?
    let shared = _pair(both, both)?
    let small = _Object(2, "40000 d\x00" + pair.id)?
    let large = _Object(2, "40000 d\x00" + shared.id)?
    let a = _Fixture.commit(small, [], "a")?
    let b = _Fixture.commit(large, [a], "b")?
    let c = _Fixture.commit(small, [b], "c")?
    let objects: Array[_Object] val =
      [left; right; both; pair; shared; small; large; a; b; c]
    let more = _Fixture.snapshot(b, objects)?
    let less = _Fixture.snapshot(c, objects)?
    let bytes = large.body.size() + shared.body.size() + (2 * both.body.size())
    let entries: USize = 1 + 2 + (2 * 2)
    for view in [more; less].values() do
      let paths: USize = 1 + (2 * 3) + (if view is more then 10 else 0 end)
      let db = view._store()
      let id = view.commit
      let tree = view._tree_id()
      let exact =
        recover val _Additions(db, id, tree, bytes, entries, paths)("d") end
      if view is more then
        _Added.paths(h, exact, ["d/a/y"; "d/b/x"])?
        _Added.paths(h, view.additions("d/a"), ["d/a/y"])?
      else
        _Added.paths(h, exact, [])?
      end
      h.assert_true(_Additions(db, id, tree, bytes - 1)("d") is InvalidData)
      let too_many = _Additions(db, id, tree, bytes, entries - 1)
      h.assert_true(too_many("d") is InvalidData)
      let too_long = _Additions(db, id, tree, bytes, entries, paths - 1)
      h.assert_true(too_long("d") is InvalidData)
    end

    for count in [as USize: 64; 65].values() do
      let path: String = "a".repeat_str(count, "/")
      _limit(h, _nested(file, "a", count)?, path, count == 64)?
    end
    for length in [as USize: 4096; 4097].values() do
      let leaf: String = "x" * (length - 2)
      _limit(h, _nested(file, leaf, 2)?, "a/" + leaf, length == 4096)?
    end

  fun _pair(a: _Object, b: _Object): _Object ? =>
    _Object(2, "40000 a\x00" + a.id + "40000 b\x00" + b.id)?

  fun _nested(file: _Object, leaf: String, count: USize): Snapshot ? =>
    let items = recover iso Array[_Object] end
    var tree = _Object(2, "100644 " + leaf + "\x00" + file.id)?
    items.push(tree)
    for i in Range[USize].till(1, count) do
      tree = _Object(2, "40000 a\x00" + tree.id)?
      items.push(tree)
    end
    let tip = _Fixture.commit(tree, [], "deep")?
    items.push(tip)
    _Fixture.snapshot(tip, consume items)?

  fun _limit(h: TestHelper, view: Snapshot, path: String, valid: Bool) ? =>
    for selector in [""; "a"].values() do
      if valid then
        _Added.paths(h, view.additions(selector), [path])?
      else
        h.assert_true(view.additions(selector) is InvalidData)
      end
    end
