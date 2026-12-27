use "pony_test"

class \nodoc\ iso _TestCompareHistory is UnitTest
  fun name(): String => "git/compare-history"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let a = _Fixture.commit(tree, [root], "a")?
    let b = _Fixture.commit(tree, [root], "b")?
    let x = _Fixture.commit(tree, [a; b; a], "x")?
    let y = _Fixture.commit(tree, [b; a], "y")?
    let z = _Fixture.commit(tree, [x], "z")?
    let left = _Fixture.snapshot(z, recover val [tree; root; a; b; x; z] end)?
    let right = _Fixture.snapshot(y, recover val [tree; root; a; b; y] end)?
    let initial = _Fixture.snapshot(root, recover val [tree; root] end)?
    let other = _Fixture.commit(tree, [], "other")?
    let orphan = _Fixture.snapshot(other, recover val [tree; other] end)?
    _check(h, left, right, 2, 1, [a; b])?
    _check(h, right, left, 1, 2, [a; b])?
    _check(h, left, initial, 4, 0, [root])?
    _check(h, left, orphan, 5, 1, [])?
    let shallow = _Fixture.snapshot(z, recover val [tree; z] end)?
    _check(h, shallow, left, 0, 0, [z])?
    h.assert_true(CompareHistory(shallow, right) is MissingObject)
    h.assert_true(CompareHistory(right, shallow) is MissingObject)

  fun _check(
    h: TestHelper,
    local: Snapshot,
    upstream: Snapshot,
    ahead: USize,
    behind: USize,
    expected: Array[_Object] box)
    ?
  =>
    let result = CompareHistory(local, upstream) as HistoryComparison
    h.assert_eq[USize](ahead, result.ahead)
    h.assert_eq[USize](behind, result.behind)
    h.assert_eq[USize](expected.size(), result.bases.size())
    for obj in expected.values() do
      let id = ObjectId._create(obj.id)
      h.assert_true(result.bases.contains(id, {(a, b) => a == b }))
    end
