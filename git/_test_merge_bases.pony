use "pony_test"

class \nodoc\ iso _TestMergeBases is UnitTest
  fun name(): String => "git/merge-bases"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let a = _Fixture.commit(tree, [root], "a")?
    let b = _Fixture.commit(tree, [root], "b")?
    let c = _Fixture.commit(tree, [root], "c")?
    let left = _Fixture.commit(tree, [a; b; c], "left")?
    let right = _Fixture.commit(tree, [c; b; a], "right")?
    let x =
      _Fixture.snapshot(left, recover val [tree; root; a; b; c; left] end)?
    let y =
      _Fixture.snapshot(right, recover val [tree; root; a; b; c; right] end)?
    _check(h, MergeBases(x, y), [a; b; c])?
    _check(h, MergeBases(y, x), [a; b; c])?
    _check(h, MergeBases(x, x), [left])?
    let first = _Fixture.snapshot(a, recover val [tree; root; a] end)?
    let second = _Fixture.snapshot(b, recover val [tree; root; b] end)?
    _check(h, MergeBases(x, first), [a])?
    _check(h, MergeBases(first, second), [root])?
    let orphan = _Fixture.commit(tree, [], "orphan")?
    let separate = _Fixture.snapshot(orphan, recover val [tree; orphan] end)?
    _check(h, MergeBases(x, separate), [])?

    let initial = _Fixture.snapshot(root, recover val [tree; root] end)?
    let zero = _HistoryWalk(initial._store(), separate._store(), 0, 0)
    h.assert_true(zero(initial.commit, separate.commit) is InvalidData)
    let one = _HistoryWalk(initial._store(), separate._store(), 1, 0)
    let empty = one(initial.commit, separate.commit) as HistoryComparison
    h.assert_eq[USize](0, empty.bases.size())

    let shallow = _Fixture.snapshot(a, recover val [tree; a] end)?
    _check(h, MergeBases(shallow, first), [a])?
    h.assert_true(MergeBases(shallow, x) is MissingObject)
    h.assert_true(MergeBases(x, shallow) is MissingObject)

    let repeated = _Fixture.commit(tree, [a; a], "repeat")?
    let z =
      _Fixture.snapshot(repeated, recover val [tree; root; a; repeated] end)?
    _check(h, MergeBases(x, z), [a])?
    let exact = _HistoryWalk(z._store(), first._store(), 3, 3)
    let counts = exact(z.commit, first.commit) as HistoryComparison
    let ids = counts.bases
    h.assert_eq[USize](1, counts.ahead)
    h.assert_eq[USize](0, counts.behind)
    h.assert_eq[USize](1, ids.size())
    h.assert_true(first.commit == ids(0)?)
    let few = _HistoryWalk(first._store(), z._store(), 2, 3)
    h.assert_true(few(first.commit, z.commit) is InvalidData)
    let links = _HistoryWalk(z._store(), first._store(), 3, 2)
    h.assert_true(links(z.commit, first.commit) is InvalidData)

  fun _check(
    h: TestHelper,
    result: (Array[ObjectId] val | GitError),
    expected: Array[_Object] box)
    ?
  =>
    let ids = result as Array[ObjectId] val
    h.assert_eq[USize](expected.size(), ids.size())
    for obj in expected.values() do
      h.assert_true(ids.contains(ObjectId._create(obj.id), {(a, b) => a == b }))
    end
