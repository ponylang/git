use "collections"
use "pony_test"

class \nodoc\ iso _TestMatches is UnitTest
  fun name(): String => "git/matching-ids"

  fun apply(h: TestHelper) ? =>
    let zero = _Names.zero()
    let zeros = zero.trim(5)
    let high = "ffffffffffffffffffffffffffffffffffffffff"
    let lower = _Hex.decode("abcd7" + high.trim(5))?
    let first = _Hex.decode("abcd8" + zeros)?
    let last = _Hex.decode("abcd8" + high.trim(5))?
    let upper = _Hex.decode("abcd9" + zeros)?
    let header: String = "PACK" + _IndexFixture.word(2) + _IndexFixture.word(4)
    let data =
      _IndexFixture.index(
        [lower; first; last; upper], [12; 16; 20; 24], [1; 2; 3; 4], first)?
    let idx = _Index(data, header, first, 52, _Hex(first)) as _PackIndex
    let matches = _Matches("abcd8", 2)?
    h.assert_true(matches.add(last)?)
    idx.matching_ids(matches)?
    let result = matches.result()
    h.assert_eq[USize](2, result.size())
    h.assert_eq[String](_Hex(first), result(0)?.hex)
    h.assert_eq[String](_Hex(last), result(1)?.hex)
    h.assert_error({()? => idx.matching_ids(_Matches("abcd8", 1)?)? })
    let all = _Matches("abcd")?
    idx.matching_ids(all)?
    h.assert_eq[USize](4, all.result().size())
    let absent = _Matches("ffff")?
    idx.matching_ids(absent)?
    h.assert_eq[USize](0, absent.result().size())
    let sentinel = _Matches("0000")?
    sentinel.add(_Hex.decode(zero)?)?
    h.assert_eq[USize](0, sentinel.result().size())

    let tree = _Object(2, "")?
    let commit = _Fixture.commit(tree, [], "test")?
    let view = _Fixture.snapshot(commit, recover val [commit; tree] end)?
    let refs: Map[String, ObjectId] val = recover val Map[String, ObjectId] end
    let repo = Repository._create(refs, view._store())
    let synthetic: _Objects =
      recover val
        let store = Map[String, _Object]
        store(_Hex.decode(zero)?) = tree
        store(commit.id) = commit
        store
      end
    let inventory = Repository._create(refs, synthetic).object_ids()
    h.assert_eq[USize](1, inventory.size())
    h.assert_eq[String](_Hex(commit.id), inventory(0)?.hex)
    for bad in [as String: ""; "abc"; "ABCD"; "xyz0"; zero + "0"].values() do
      h.assert_true(view.matching_ids(bad) is InvalidRequest)
      h.assert_true(repo.matching_ids(bad) is InvalidRequest)
    end
    for missing in [high; zero].values() do
      let a = view.matching_ids(missing) as Array[ObjectId] val
      let b = repo.matching_ids(missing) as Array[ObjectId] val
      h.assert_eq[USize](0, a.size())
      h.assert_eq[USize](0, b.size())
    end
    for raw in [tree.id; commit.id].values() do
      let hex = _Hex(raw)
      h.assert_true(_Matches(hex, 0)?.scan(view._store()) is InvalidData)
      for n in [as USize: 4; 5; 39; 40].values() do
        let prefix = hex.trim(0, n)
        let a = view.matching_ids(prefix) as Array[ObjectId] val
        let b = repo.matching_ids(prefix) as Array[ObjectId] val
        h.assert_eq[USize](1, a.size())
        h.assert_eq[USize](1, b.size())
        h.assert_eq[String](hex, a(0)?.hex)
        h.assert_eq[String](hex, b(0)?.hex)
      end
    end
