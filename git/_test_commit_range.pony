use "collections"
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

    h.assert_true(shallow.reachable_commits() is MissingObject)
    let all = _Fixture.snapshot(left, recover val [tree; root; a; b; left] end)?
    let objects = all._store()
    let walk = _HistoryWalk(objects, objects, 4, 5)
    _check(h, walk.range(None, all.commit), [left; b; a; root])?
    let small = _HistoryWalk(objects, objects, 3, 5)
    h.assert_true(small.range(None, all.commit) is InvalidData)
    let short = _HistoryWalk(objects, objects, 4, 4)
    h.assert_true(short.range(None, all.commit) is InvalidData)
    let single = _HistoryWalk(objects, objects, 1, 0)
    _check(h, single.range(None, base.commit), [root])?
    let empty = _HistoryWalk(objects, objects, 0, 0)
    h.assert_true(empty.range(None, base.commit) is InvalidData)
    for edges in Range[USize].till(0, 64) do _graph(h, tree, edges)? end

  fun _graph(h: TestHelper, tree: _Object, edges: USize) ? =>
    // Four commits allow six possible edges to earlier commits.
    let keys = Array[String]
    let nodes = Array[_Object]
    let ancestors = Array[USize]
    var bit: USize = 1
    for i in Range[USize].till(0, 4) do
      let parents = Array[_Object]
      var mask: USize = 1 << i
      for (j, prior) in nodes.pairs() do
        if (edges and bit) != 0 then
          parents.push(prior)
          mask = mask or ancestors(j)?
        end
        bit = bit << 1
      end
      nodes.push(_Fixture.commit(tree, parents, i.string())?)
      keys.push(_Hex(nodes(i)?.id))
      ancestors.push(mask)
    end
    let items = recover iso Array[_Object] end
    items.push(tree)
    for obj in nodes.values() do items.push(obj) end
    let snapshot = _Fixture.snapshot(nodes(3)?, consume items)?
    let ids = snapshot.reachable_commits() as Array[ObjectId] val
    h.assert_true(ids(0)? == snapshot.commit)
    h.assert_eq[USize](ancestors(3)?.popcount(), ids.size())
    var seen: USize = 0
    for id in ids.values() do
      let i = keys.find(id.hex where predicate = {(a, b) => a == b })?
      h.assert_eq[USize](0, seen and ancestors(i)?)
      seen = seen or (USize(1) << i)
    end
    h.assert_eq[USize](ancestors(3)?, seen)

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
