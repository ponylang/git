use "pony_test"

class \nodoc\ iso _TestFirstParent is UnitTest
  fun name(): String => "git/first-parent"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let main = _Fixture.commit(tree, [root], "main")?
    let side = _Fixture.commit(tree, [root], "side")?
    let tip = _Fixture.commit(tree, [main; side], "merge")?
    let marker = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let objects: Array[_Object] val =
      recover val [tree; tip; main; root; marker] end
    let view = _Fixture.snapshot(marker, objects)?
    h.assert_true(view.first_parent_log(1, view.tip) is Unsupported)
    let all = view.first_parent_log(1_000) as Array[CommitInfo] val
    h.assert_eq[USize](3, all.size())
    h.assert_true(view.commit == all(0)?.id)
    h.assert_eq[String]("main", all(1)?.message)
    h.assert_eq[String]("root", all(2)?.message)
    let page = view.first_parent_log(2) as Array[CommitInfo] val
    h.assert_eq[USize](2, page.size())
    let next = view.first_parent_log(2, page(1)?.parents(0)?)
      as Array[CommitInfo] val
    h.assert_eq[USize](1, next.size())
    h.assert_true(all(2)?.id == next(0)?.id)
    h.assert_true(view.first_parent_log(0) is InvalidRequest)
    h.assert_true(view.first_parent_log(1_001) is InvalidRequest)
    let store = view._store()
    let over = _FirstParent.page(store, view.commit, false, 3, 2)
    h.assert_true(over is InvalidData)
    let exact = _FirstParent.page(store, view.commit, false, 3, 3)
      as Array[CommitInfo] val
    h.assert_eq[USize](3, exact.size())

    let shallow = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    let one = shallow.first_parent_log(1) as Array[CommitInfo] val
    h.assert_true(view.commit == one(0)?.id)
    h.assert_true(shallow.first_parent_log(2) is MissingObject)
    let annotation = _Object(4, "object " + _Hex(root.id) + "\ntype commit\n")?
    let child = _Fixture.commit(tree, [annotation], "bad parent")?
    let bad =
      _Fixture.snapshot(child, recover val [tree; child; annotation; root] end)?
    let start = bad.first_parent_log(1) as Array[CommitInfo] val
    h.assert_true(bad.first_parent_log(2) is Unsupported)
    h.assert_true(bad.first_parent_log(1, start(0)?.parents(0)?) is Unsupported)
    let incomplete = _Object(1, "tree " + _Hex(tree.id) + "\n\n")?
    let broken =
      _Fixture.snapshot(incomplete, recover val [tree; incomplete] end)?
    h.assert_true(broken.first_parent_log(1) is InvalidData)
