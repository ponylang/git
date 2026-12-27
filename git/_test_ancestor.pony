use "pony_test"

class \nodoc\ iso _TestAncestor is UnitTest
  fun name(): String => "git/resolve-ancestor"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let left = _Fixture.commit(tree, [root], "left")?
    let right = _Fixture.commit(tree, [root], "right")?
    let tip = _Fixture.commit(tree, [left; right], "merge")?
    let marker = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let child = _Fixture.commit(tree, [tip], "after merge")?
    let objects: Array[_Object] val =
      recover val [tree; tip; left; right; root; marker; child] end
    let view = _Fixture.snapshot(marker, objects)?
    for pair in
      [ ("^", left); ("~", left); ("~1", left); ("^01", left)
        ("^0", tip); ("~0", tip); ("^2", right); ("^02~", root)
        ("~2", root); ("^^", root); ("^0^2~0^", root) ].values()
    do
      (let suffix, let expected) = pair
      let found = view.resolve_ancestor(suffix) as ObjectId
      h.assert_eq[String](_Hex(expected.id), found.hex)
    end
    let branch = ObjectId._create(right.id)
    let next = ObjectId._create(child.id)
    h.assert_true((view.resolve_ancestor("~1^2", next) as ObjectId) == branch)
    let first = view.resolve_ancestor("^", branch) as ObjectId
    h.assert_eq[String](_Hex(root.id), first.hex)
    h.assert_true(view.resolve_ancestor("^0", view.tip) is Unsupported)
    h.assert_true(view.resolve_ancestor("^3") is None)
    h.assert_true(view.resolve_ancestor("~3") is None)
    h.assert_true(view.resolve_ancestor("^100000") is None)
    let shallow = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    h.assert_true(shallow.resolve_ancestor("^") is MissingObject)
    h.assert_true(shallow.resolve_ancestor("^3") is None)
    h.assert_true((shallow.resolve_ancestor("^0") as ObjectId) == view.commit)
    let bad = _Fixture.commit(tree, [marker], "bad")?
    let broken =
      _Fixture.snapshot(bad, recover val [tree; bad; marker; tip] end)?
    h.assert_true(broken.resolve_ancestor("^") is Unsupported)

    let store = view._store()
    let steps = _Ancestor.parse("^2") as Array[USize] val
    h.assert_true(_Ancestor(store, view.commit, false, steps, 2) is InvalidData)
    let exact = _Ancestor(store, view.commit, false, steps, 3) as ObjectId
    h.assert_true(exact == branch)
    let zeros = recover val String.from_array(Array[U8].init('0', 4095)) end
    let zero = view.resolve_ancestor("^" + zeros) as ObjectId
    h.assert_true(zero == view.commit)
    let full = _Ancestor.parse("~999^") as Array[USize] val
    h.assert_eq[USize](1_000, full.size())
    let other = _Ancestor.parse("^~999") as Array[USize] val
    h.assert_eq[USize](1_000, other.size())
    let long: String = "^0" + zeros
    for invalid in
      [ ""; "1"; "~+1"; "^2x"; "~ 1"; "^2\x00"; "^-1"; "~1001"; "^100001"
        "^999999999999999999999"; "^3x"; "~1000^"; "^~1000"; long ].values()
    do
      h.assert_true(shallow.resolve_ancestor(invalid) is InvalidRequest)
    end
