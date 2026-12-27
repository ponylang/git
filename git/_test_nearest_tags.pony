use "collections"
use "files"
use "pony_test"

class \nodoc\ iso _TestNearestTags is UnitTest
  fun name(): String => "git/nearest-tags"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let main = _Fixture.commit(tree, [root], "main")?
    let side = _Fixture.commit(tree, [root], "side")?
    let tip = _Fixture.commit(tree, [main; side], "tip")?
    let objects = _objects([tip; main; root; side])
    let start = ObjectId._create(tip.id)
    let order: Array[_Object] = [tip; main; root; side]
    for mask in Range[USize].till(0, 16) do
      let refs = recover iso Map[String, ObjectId] end
      refs("HEAD") = start
      let names = recover iso Map[String, ObjectId] end
      names("HEAD") = start
      names("refs/tags/ci") = start
      var nearest: USize = 3
      for (i, obj) in order.pairs() do
        if (mask and (1 << i)) != 0 then
          refs("refs/tags/" + i.string()) = ObjectId._create(obj.id)
          names("refs/tags/v" + i.string()) = ObjectId._create(obj.id)
          nearest = nearest.min(i)
        end
      end
      let repo = Repository._create(consume refs, objects)
      let tagged = Repository._create(consume names, objects)
      for (result, prefix) in
        [ (repo.nearest_first_parent_tags(start), "")
          (repo.nearest_first_parent_tags("HEAD"), "")
          (tagged.nearest_first_parent_tags(start, "v"), "v")
          (tagged.nearest_first_parent_tags("HEAD", "v"), "v")].values()
      do
        if nearest == 3 then
          h.assert_true(result is None)
        else
          let hit = result as TaggedCommit
          h.assert_eq[String](_Hex(order(nearest)?.id), hit.commit.hex)
          h.assert_eq[USize](nearest, hit.distance)
          h.assert_eq[USize](1, hit.names.size())
          h.assert_eq[String](
            "refs/tags/" + prefix + nearest.string(), hit.names(0)?)
        end
      end
    end
    _partial(h, tree, side, main)?
    _aliases(h, tree, root)?
    _chain(h, root)?
    _local(h, root, main)?

  fun _objects(items: Array[_Object] box): _Objects =>
    let store = recover iso Map[String, _Object] end
    for obj in items.values() do store(obj.id) = obj end
    consume store

  fun _refs(pairs: Array[(String, _Object)] box): Map[String, ObjectId] val =>
    let refs = recover iso Map[String, ObjectId] end
    for (name', item) in pairs.values() do
      refs(name') = ObjectId._create(item.id)
    end
    consume refs

  fun _tag(obj: _Object, kind: String): _Object ? =>
    let body: String =
      "object " + _Hex(obj.id) + "\ntype " + kind + "\ntag internal\n\n"
    _Object(4, body)?

  fun _partial(h: TestHelper, tree: _Object, side: _Object, main: _Object) ? =>
    let tip = _Fixture.commit(tree, [main; side; side], "merge")?
    let start = ObjectId._create(tip.id)
    let refs = _refs([("refs/tags/winner", main)])
    let items = _objects([tip; main])
    let hit = _NearTags(items, refs, start, false, 2, 4) as TaggedCommit
    h.assert_eq[USize](1, hit.distance)
    h.assert_true(_NearTags(items, refs, start, false, 1, 4) is InvalidData)
    h.assert_true(_NearTags(items, refs, start, false, 2, 3) is InvalidData)
    let mixed = _refs([("refs/tags/ci", tip); ("refs/tags/v", main)])
    let reached = _NearTags(items, mixed, start, false, 2, 4, "v")
      as TaggedCommit
    h.assert_eq[USize](1, reached.distance)
    h.assert_true(
      _NearTags(items, mixed, start, false, 1, 4, "v") is InvalidData)
    h.assert_true(
      _NearTags(items, mixed, start, false, 2, 3, "v") is InvalidData)
    let none = _refs([])
    h.assert_true(_NearTags(items, none, start, false, 0, 4) is InvalidData)
    h.assert_true(_NearTags(items, none, start, false, 1, 2) is InvalidData)
    let miss = Repository._create(none, items)
    h.assert_true(miss.nearest_first_parent_tags(start) is None)
    h.assert_true(miss.nearest_first_parent_tags(start.hex) is MissingRef)
    let absent = ObjectId._create(side.id)
    h.assert_true(miss.nearest_first_parent_tags(absent) is MissingObject)
    let unrelated = _refs([("refs/tags/other", side)])
    let gap = Repository._create(unrelated, _objects([tip; main; side]))
    h.assert_true(gap.nearest_first_parent_tags(start) is MissingObject)
    h.assert_true(gap.nearest_first_parent_tags(start, "o") is MissingObject)
    h.assert_true(gap.nearest_first_parent_tags(start, "v") is None)
    h.assert_true(gap.nearest_first_parent_tags("HEAD", "v") is MissingRef)
    let blob = _Object(3, "data")?
    let noncommits = _refs([("refs/tags/t", tree); ("refs/tags/b", blob)])
    let skip = Repository._create(noncommits, _objects([tip; tree; blob]))
    h.assert_true(skip.nearest_first_parent_tags(start) is None)
    h.assert_true(skip.nearest_first_parent_tags("refs/tags/b") is Unsupported)
    h.assert_true(
      skip.nearest_first_parent_tags(ObjectId._create(tree.id)) is Unsupported)
    let bad = _Object(1, "tree " + _Hex(tree.id) + "\n\n")?
    let parent = _Fixture.commit(tree, [bad], "child")?
    let store = _objects([bad; parent; main])
    let malformed = Repository._create(none, store)
    h.assert_true(
      malformed.nearest_first_parent_tags(ObjectId._create(bad.id)) is
        InvalidData)
    h.assert_true(
      malformed.nearest_first_parent_tags(ObjectId._create(bad.id), "v") is
        InvalidData)
    let tagged = _refs([("refs/tags/bad", bad); ("refs/tags/m", main)])
    let broken = Repository._create(tagged, store)
    h.assert_true(
      broken.nearest_first_parent_tags(ObjectId._create(parent.id)) is
        InvalidData)
    let exact = broken.nearest_first_parent_tags("refs/tags/m") as TaggedCommit
    h.assert_eq[USize](0, exact.distance)
    let wrong = _tag(main, "commit")?
    let child = _Fixture.commit(tree, [wrong], "wrong")?
    let wrong_parent = Repository._create(refs, _objects([main; wrong; child]))
    let id = ObjectId._create(child.id)
    h.assert_true(wrong_parent.nearest_first_parent_tags(id) is Unsupported)

  fun _aliases(h: TestHelper, tree: _Object, root: _Object) ? =>
    let inner = _tag(root, "commit")?
    let outer = _tag(inner, "tag")?
    let high: String = "refs/tags/" + String.from_array([255])
    let refs =
      _refs(
        [ ("refs/tags/v2", outer); ("refs/tags/v10", inner)
          (high, outer); ("refs/tags/Z/a", root)
          ("refs/heads/main", outer); ("HEAD", root)])
    let repo = Repository._create(refs, _objects([outer; inner; root]))
    let pin = ObjectId._create(outer.id)
    h.assert_true(repo.nearest_first_parent_tags(pin) is Unsupported)
    h.assert_true(repo.nearest_first_parent_tags("v2") is MissingRef)
    for key in ["refs/tags/v2"; "refs/heads/main"; "HEAD"].values() do
      let hit = repo.nearest_first_parent_tags(key) as TaggedCommit
      h.assert_eq[String](_Hex(root.id), hit.commit.hex)
      h.assert_eq[USize](0, hit.distance)
      h.assert_array_eq[String](
        ["refs/tags/Z/a"; "refs/tags/v10"; "refs/tags/v2"; high], hit.names)
    end
    let selected = repo.nearest_first_parent_tags("refs/tags/Z/a", "v")
      as TaggedCommit
    h.assert_array_eq[String](["refs/tags/v10"; "refs/tags/v2"], selected.names)
    let all = repo.nearest_first_parent_tags("HEAD", "") as TaggedCommit
    h.assert_eq[USize](4, all.names.size())
    for (prefix, expected) in
      [ ("Z/", "refs/tags/Z/a"); ("v2", "refs/tags/v2")
        (String.from_array([255]), high)].values()
    do
      let found = repo.nearest_first_parent_tags("refs/tags/v2", prefix)
        as TaggedCommit
      h.assert_array_eq[String]([expected], found.names)
    end
    for miss in
      ["V"; "v*"; "refs/tags/v"; "2"; "v\x00"; "v2x"; "v".mul(1025)].values()
    do
      h.assert_true(repo.nearest_first_parent_tags("HEAD", miss) is None)
    end
    h.assert_true(repo.nearest_first_parent_tags(pin, "other") is Unsupported)
    let nested = "refs/tags/refs/tags/v1.0"
    let special = _refs([("HEAD", root); (nested, root)])
    let view = Repository._create(special, _objects([root]))
    let match' = view.nearest_first_parent_tags("HEAD", "refs/tags/v1.")
      as TaggedCommit
    h.assert_array_eq[String]([nested], match'.names)
    let invalid = _tag(root, "tree")?
    let branch = _refs([("HEAD", invalid)])
    let wrong = Repository._create(branch, _objects([invalid; root]))
    h.assert_true(wrong.nearest_first_parent_tags("HEAD") is InvalidData)
    let missing = _tag(tree, "tree")?
    let malformed = _Object(4, "bad")?
    let store = _objects([root; invalid; missing; malformed])
    for obj in [invalid; malformed; missing; tree].values() do
      let good = "refs/tags/v-good"
      let bad = "refs/tags/v-bad"
      let names = _refs([(good, root); (bad, obj)])
      let repo' = Repository._create(names, store)
      let hit = repo'.nearest_first_parent_tags(good, "v-g") as TaggedCommit
      h.assert_array_eq[String]([good], hit.names)
      let result = repo'.nearest_first_parent_tags(good)
      h.assert_true(repo'.nearest_first_parent_tags(good, "v") is result)
      h.assert_true(repo'.nearest_first_parent_tags(bad, "none") is result)
      if (obj is missing) or (obj is tree) then
        h.assert_true(result is MissingObject)
      else
        h.assert_true(result is InvalidData)
      end
    end

  fun _chain(h: TestHelper, root: _Object) ? =>
    let bottom = _tag(root, "commit")?
    let chain: Array[_Object] = [root; bottom]
    var top = bottom
    for i in Range[USize].till(1, 32) do
      top = _tag(top, "tag")?
      chain.push(top)
    end
    let over = _tag(top, "tag")?
    let wrong = _tag(bottom, "commit")?
    chain .> push(over) .> push(wrong)
    let store = _objects(chain)
    for item in [top; over; wrong].values() do
      let refs =
        _refs(
          [ ("HEAD", top); ("refs/tags/a", top); ("refs/tags/b", item)])
      let repo = Repository._create(refs, store)
      let one = repo.nearest_first_parent_tags("HEAD", "a") as TaggedCommit
      h.assert_array_eq[String](["refs/tags/a"], one.names)
      let result = repo.nearest_first_parent_tags("HEAD")
      if item is top then
        let hit = result as TaggedCommit
        h.assert_array_eq[String](["refs/tags/a"; "refs/tags/b"], hit.names)
      else
        h.assert_true(result is InvalidData)
      end
    end

  fun _local(h: TestHelper, root: _Object, main: _Object) ? =>
    let dir = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
    try
      h.assert_true(dir.join("refs/tags")?.mkdir())
      let id = ObjectId._create(main.id)
      let alias = "refs/tags/alias"
      let key = "refs/tags/v"
      _IndexFixture.write(dir, "HEAD", id.hex + "\n")?
      h.assert_true(
        OpenRepository.nearest_first_parent_tags(dir, id) is ReadFailed)
      h.assert_true(dir.join("objects/pack")?.mkdir())
      let records = Array[String]
      for item in [root; main].values() do
        let pack = _WritePack(recover val [item] end)?
        records.push(pack.trim(12, pack.size() - 20))
      end
      _IndexFixture.pack(dir, [root; main], records)?
      _IndexFixture.write(dir, alias, "ref: " + key + "\n")?
      _IndexFixture.write(dir, "refs/tags/gone", "ref: refs/tags/missing\n")?
      _IndexFixture.write(
        dir,
        "packed-refs",
        _Hex(root.id) + " " + key + "\n^" + id.hex + "\n")?
      let repo = OpenRepository(dir) as Repository
      // The start and the tag target each cost one independent record.
      let target = _refs([("refs/tags/other", main)])
      let origin = ObjectId._create(root.id)
      for limit in [as USize: 1; 2].values() do
        let reader = _Local(dir)
        let path = dir.join("objects")?
        let budget = _Budget(where count = limit)
        let store = _IndexedStore(reader, path, reader._list(path)?, budget)
        let found = store.nearest_first_parent_tags(target, origin, false)
        if limit == 1 then
          h.assert_true(found is InvalidData)
        else
          h.assert_true(found is None)
        end
      end
      let reader' = _Local(dir)
      let path' = dir.join("objects")?
      let small =
        _IndexedStore(
          reader', path', reader'._list(path')?, _Budget(where count = 1))
      h.assert_true(
        small.nearest_first_parent_tags(target, origin, false, "v") is None)
      let filtered = OpenRepository.nearest_first_parent_tags(dir, id, "al")
        as TaggedCommit
      h.assert_eq[USize](1, filtered.distance)
      h.assert_array_eq[String]([alias], filtered.names)
      let first = OpenRepository.nearest_first_parent_tags(dir, id)
        as TaggedCommit
      h.assert_eq[USize](1, first.distance)
      h.assert_array_eq[String]([alias; key], first.names)
      _IndexFixture.write(dir, key, id.hex + "\n")?
      let now = OpenRepository.nearest_first_parent_tags(dir, id)
        as TaggedCommit
      h.assert_eq[USize](0, now.distance)
      h.assert_array_eq[String]([alias; key], now.names)
      let old = repo.nearest_first_parent_tags(id) as TaggedCommit
      h.assert_eq[USize](1, old.distance)
      _IndexFixture.write(dir, "refs/tags/cycle", "ref: refs/tags/cycle\n")?
      h.assert_true(
        OpenRepository.nearest_first_parent_tags(dir, id) is InvalidData)
      h.assert_true(
        OpenRepository.nearest_first_parent_tags(dir, id, "v") is InvalidData)
    else
      error
    then
      h.assert_true(dir.remove())
    end
