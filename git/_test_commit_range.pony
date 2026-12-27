use "pony_test"

class \nodoc\ iso _TestCommitRange is UnitTest
  fun name(): String => "git/commit-range"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let a = _Fixture.commit(tree, [root], "a")?
    let b = _Fixture.commit(tree, [a], "b")?
    let base = _Fixture.snapshot(root, recover val [tree; root] end)?
    let shallow = _Fixture.snapshot(b, recover val [tree; b] end)?
    _check(h, CommitRange(shallow, shallow), [])?
    h.assert_true(CommitRange(base, shallow) is MissingObject)
    h.assert_true(CommitRange(shallow, base) is MissingObject)

    // The tip store lacks the shared root. Since b descends from a,
    // both parent orders must place b before a.
    let left = _Fixture.commit(tree, [a; b; b], "left")?
    let right = _Fixture.commit(tree, [b; a], "right")?
    let x = _Fixture.snapshot(left, recover val [tree; a; b; left] end)?
    let y = _Fixture.snapshot(right, recover val [tree; a; b; right] end)?
    _check(h, CommitRange(base, x), [left; b; a])?
    _check(h, CommitRange(base, y), [right; b; a])?
    let full = _Fixture.snapshot(b, recover val [tree; root; a; b] end)?
    _check(h, CommitRange(full, x), [left])?
    _check(h, CommitRange(full, base), [])?
    let other = _Fixture.commit(tree, [], "other")?
    let separate = _Fixture.snapshot(other, recover val [tree; other] end)?
    _check(h, CommitRange(separate, full), [b; a; root])?

    let exact = _HistoryWalk(base._store(), x._store(), 3, 5)
    _check(h, exact.range(base.commit, x.commit), [left; b; a])?
    let few = _HistoryWalk(base._store(), x._store(), 2, 5)
    h.assert_true(few.range(base.commit, x.commit) is InvalidData)
    let links = _HistoryWalk(base._store(), x._store(), 3, 4)
    h.assert_true(links.range(base.commit, x.commit) is InvalidData)

  fun _check(
    h: TestHelper,
    result: (Array[ObjectId] val | GitError),
    expected: Array[_Object] box)
    ?
  =>
    let ids = result as Array[ObjectId] val
    h.assert_eq[USize](expected.size(), ids.size())
    for (i, obj) in expected.pairs() do
      h.assert_true(ids(i)? == ObjectId._create(obj.id))
    end
