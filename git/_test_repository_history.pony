use "pony_test"

class \nodoc\ iso _TestRepositoryHistory is UnitTest
  fun name(): String => "git/repository-history"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let main = _Fixture.commit(tree, [root], "main")?
    let side = _Fixture.commit(tree, [root], "side")?
    let tip = _Fixture.commit(tree, [main; side], "merge")?
    let id = ObjectId._create(tip.id)
    let first = ObjectId._create(main.id)
    let second = ObjectId._create(side.id)
    let last = ObjectId._create(root.id)
    let repo = _open(recover val [tip; main; root] end)?
    h.assert_true(repo.at_id(id.hex) is MissingObject)
    let info = repo.info(id) as CommitInfo
    h.assert_true(info.id == id)
    h.assert_eq[String](_Hex(tree.id), info.tree.hex)
    h.assert_eq[String]("merge", info.message)
    h.assert_eq[USize](2, info.parents.size())
    h.assert_true(info.parents(0)? == first)
    h.assert_true(info.parents(1)? == second)
    h.assert_true(repo.resolve_ancestor(id, "^2") is MissingObject)
    h.assert_true(repo.resolve_ancestor(id, "^3") is None)
    h.assert_true((repo.resolve_ancestor(id, "~2") as ObjectId) == last)
    let both = _open(recover val [tip; main; side; root] end)?
    h.assert_true((both.resolve_ancestor(id, "^2") as ObjectId) == second)
    let expected = [id; first; last]
    for limit in [as USize: 1; 2; 3; 4; 1_000].values() do
      var pos: USize = 0
      var start = id
      while pos < expected.size() do
        let page = repo.first_parent_log(start, limit) as Array[CommitInfo] val
        h.assert_eq[USize](limit.min(expected.size() - pos), page.size())
        if page.size() == 0 then error end
        for item in page.values() do
          h.assert_true(expected(pos)? == item.id)
          pos = pos + 1
        end
        let parents = page(page.size() - 1)?.parents
        if pos == expected.size() then h.assert_eq[USize](0, parents.size())
        else start = parents(0)?
        end
      end
    end
    _missing(h, repo, "HEAD")
    _missing(h, repo, "refs/heads/main")
    _missing(h, repo, id.hex)
    h.assert_true(repo.info(second) is MissingObject)
    h.assert_true(repo.tag_info(second) is MissingObject)
    h.assert_true(repo.first_parent_log(second, 1) is MissingObject)
    h.assert_true(repo.resolve_ancestor(second, "^") is MissingObject)
    h.assert_true(repo.first_parent_log("HEAD", 0) is InvalidRequest)
    h.assert_true(repo.first_parent_log("HEAD", 1_001) is InvalidRequest)
    h.assert_true(repo.resolve_ancestor("HEAD", "") is InvalidRequest)
    h.assert_true(repo.resolve_ancestor("HEAD", "~1001") is InvalidRequest)
    _refs(h, tree, main, root)?
    _gaps(h, main, root)?

  fun _open(items: Array[_Object] val): Repository ? =>
    ReadPack.repository(_WritePack(items)?) as Repository

  fun _missing(h: TestHelper, repo: Repository, key: String) =>
    h.assert_true(repo.info(key) is MissingRef)
    h.assert_true(repo.tag_info(key) is MissingRef)
    h.assert_true(repo.first_parent_log(key, 1_000) is MissingRef)
    h.assert_true(repo.resolve_ancestor(key, "~1000") is MissingRef)

  fun _refs(h: TestHelper, tree: _Object, main: _Object, root: _Object) ? =>
    let inner =
      _Object(4, "object " + _Hex(main.id) + "\ntype commit\ntag inner\n\n")?
    let outer =
      _Object(4, "object " + _Hex(inner.id) + "\ntype tag\ntag outer\n\n")?
    let bad = _Fixture.commit(tree, [inner], "bad parent")?
    let refname = "refs/tags/event"
    let branch = "refs/heads/bad"
    let ad: String =
      _Packet(_Hex(root.id) + " HEAD\x00ofs-delta\n") +
      _Packet(_Hex(outer.id) + " " + refname + "\n") +
      _Packet(_Hex(bad.id) + " " + branch + "\n") + "0000"
    let all = (Discover.upload(ad) as Remote).fetch_all() as FetchAll
    let items: Array[_Object] val =
      recover val [main; root; inner; outer; bad] end
    let pack = _WritePack(items)?
    let repo = all.finish("0008NAK\n" + pack) as Repository
    let id = ObjectId._create(outer.id)
    let tip = ObjectId._create(main.id)
    let last = ObjectId._create(root.id)
    _missing(h, repo, "event")
    _missing(h, repo, "refs/heads/absent")
    h.assert_true((repo.info("HEAD") as CommitInfo).id == last)
    h.assert_true(repo.tag_info("HEAD") is None)
    for key in [as (String | ObjectId): refname; id].values() do
      h.assert_true((repo.info(key) as CommitInfo).id == tip)
      h.assert_true((repo.resolve_ancestor(key, "^0") as ObjectId) == tip)
      h.assert_true((repo.resolve_ancestor(key, "^") as ObjectId) == last)
      let annotation = repo.tag_info(key) as TagInfo
      h.assert_true(annotation.id == id)
      h.assert_eq[String](_Hex(inner.id), annotation.target.hex)
      h.assert_true(annotation.target_kind is TagKind)
    end
    let page = repo.first_parent_log(refname, 2) as Array[CommitInfo] val
    h.assert_eq[USize](2, page.size())
    h.assert_true(page(0)?.id == tip)
    h.assert_true(page(1)?.id == last)
    h.assert_true(repo.first_parent_log(id, 1) is Unsupported)
    let one = repo.first_parent_log(branch, 1) as Array[CommitInfo] val
    h.assert_eq[String](_Hex(bad.id), one(0)?.id.hex)
    h.assert_true(repo.first_parent_log(branch, 2) is Unsupported)
    h.assert_true(repo.resolve_ancestor(branch, "^") is Unsupported)
    let saved = ReadPack.repository(pack) as Repository
    _missing(h, saved, refname)
    h.assert_true(saved.first_parent_log(id, 1) is Unsupported)
    let start = (saved.info(id) as CommitInfo).id
    let again = saved.first_parent_log(start, 2) as Array[CommitInfo] val
    h.assert_eq[USize](2, again.size())
    h.assert_true(again(0)?.id == tip)
    h.assert_true(again(1)?.id == last)

  fun _gaps(h: TestHelper, main: _Object, root: _Object) ? =>
    let dangling =
      _Object(4, "object " + _Hex(root.id) + "\ntype commit\ntag gone\n\n")?
    let partial = _Object(4, "object " + _Hex(main.id) + "\n")?
    let broken = _Object(1, "bad")?
    let repo = _open(recover val [main; dangling; partial; broken] end)?
    let id = ObjectId._create(main.id)
    let one = repo.first_parent_log(id, 1) as Array[CommitInfo] val
    h.assert_true(one(0)?.id == id)
    h.assert_true(repo.first_parent_log(id, 2) is MissingObject)
    h.assert_true(repo.resolve_ancestor(id, "^") is MissingObject)
    let annotation = ObjectId._create(dangling.id)
    let found = repo.tag_info(annotation) as TagInfo
    h.assert_eq[String](_Hex(root.id), found.target.hex)
    h.assert_true(repo.info(annotation) is MissingObject)
    let short = ObjectId._create(partial.id)
    h.assert_true(repo.tag_info(short) is InvalidData)
    h.assert_true((repo.info(short) as CommitInfo).id == id)
    h.assert_true((repo.resolve_ancestor(short, "^0") as ObjectId) == id)
    let invalid = ObjectId._create(broken.id)
    h.assert_true(repo.info(invalid) is InvalidData)
    h.assert_true(repo.first_parent_log(invalid, 1) is InvalidData)
    h.assert_true(repo.resolve_ancestor(invalid, "^0") is InvalidData)

class \nodoc\ iso _TestRepositoryHistoryPairs is UnitTest
  fun name(): String => "git/repository-history-pairs"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let root = _Fixture.commit(tree, [], "root")?
    let main = _Fixture.commit(tree, [root], "main")?
    let side = _Fixture.commit(tree, [root], "side")?
    let merge = _Fixture.commit(tree, [main; side], "merge")?
    let parallel = _Fixture.commit(tree, [side; main], "parallel")?
    let orphan = _Fixture.commit(tree, [], "orphan")?
    let before =
      _Object(4, "object " + _Hex(main.id) + "\ntype commit\ntag v1\n\n")?
    let after =
      _Object(4, "object " + _Hex(merge.id) + "\ntype commit\ntag v2\n\n")?
    let refname = "refs/tags/v2"
    let remote = Discover.upload(_Fixture.ad(_Hex(after.id), refname)) as Remote
    let all = remote.fetch_all() as FetchAll
    let items: Array[_Object] val =
      recover val [root; main; side; merge; parallel; orphan; before; after] end
    let repo = all.finish("0008NAK\n" + _WritePack(items)?) as Repository
    let base = ObjectId._create(main.id)
    let tip = ObjectId._create(merge.id)
    let other = ObjectId._create(side.id)
    let unrelated = ObjectId._create(orphan.id)
    let old = ObjectId._create(before.id)
    let latest = ObjectId._create(after.id)

    for target in [as (String | ObjectId): refname; latest; tip].values() do
      let ids = repo.reachable_commits(target) as Array[ObjectId] val
      h.assert_eq[USize](4, ids.size())
      h.assert_true(ids(0)? == tip)
      h.assert_true(
        ((ids(1)? == base) and (ids(2)? == other)) or
        ((ids(1)? == other) and (ids(2)? == base)))
      h.assert_true(ids(3)? == ObjectId._create(root.id))
    end
    let single = repo.reachable_commits(unrelated) as Array[ObjectId] val
    h.assert_eq[USize](1, single.size())
    h.assert_true(single(0)? == unrelated)
    h.assert_true(repo.reachable_commits("v2") is MissingRef)
    h.assert_true(repo.reachable_commits(latest.hex) is MissingRef)
    _reachable_errors(h, tree, root, side)?

    h.assert_true(repo.includes(refname, other) as Bool)
    h.assert_true(repo.includes(latest, base) as Bool)
    h.assert_true(repo.includes(tip, tip) as Bool)
    h.assert_false(repo.includes(base, tip) as Bool)
    h.assert_false(repo.includes(tip, old) as Bool)
    h.assert_true(repo.includes("v2", other) is MissingRef)
    h.assert_true(repo.includes(latest.hex, base) is MissingRef)

    let cmp = repo.compare_history(latest, old) as HistoryComparison
    h.assert_eq[USize](2, cmp.ahead)
    h.assert_eq[USize](0, cmp.behind)
    h.assert_eq[USize](1, cmp.bases.size())
    h.assert_true(cmp.bases(0)? == base)
    let bases = repo.merge_bases(old, latest) as Array[ObjectId] val
    h.assert_eq[USize](1, bases.size())
    h.assert_true(bases(0)? == base)
    let delta = repo.commit_range(old, latest) as Array[ObjectId] val
    h.assert_eq[USize](2, delta.size())
    h.assert_true(delta(0)? == tip)
    h.assert_true(delta(1)? == other)
    let reverse = repo.commit_range(latest, base) as Array[ObjectId] val
    h.assert_eq[USize](0, reverse.size())

    let peer = ObjectId._create(parallel.id)
    let shared = repo.merge_bases(latest, peer) as Array[ObjectId] val
    let compared = repo.compare_history(peer, latest) as HistoryComparison
    for best in [shared; compared.bases].values() do
      h.assert_eq[USize](2, best.size())
      h.assert_true(
        ((best(0)? == base) and (best(1)? == other)) or
        ((best(0)? == other) and (best(1)? == base)))
    end

    let split = repo.compare_history(unrelated, latest) as HistoryComparison
    h.assert_eq[USize](1, split.ahead)
    h.assert_eq[USize](4, split.behind)
    h.assert_eq[USize](0, split.bases.size())
    let none = repo.merge_bases(latest, unrelated) as Array[ObjectId] val
    h.assert_eq[USize](0, none.size())

    let broken = _Object(1, "bad")?
    let blob = _Object(3, "raw")?
    let zero = _Object(1, "tree " + _Names.zero() + "\n\n")?
    let partial: Array[_Object] val =
      recover val [root; main; merge; after; blob; broken; zero] end
    let saved = ReadPack.repository(_WritePack(partial)?) as Repository
    h.assert_true(saved.includes(tip, base) as Bool)
    h.assert_true(saved.includes(tip, other) is MissingObject)
    h.assert_true(saved.includes(other, base) is MissingObject)
    let same = saved.compare_history(latest, tip) as HistoryComparison
    h.assert_eq[USize](0, same.ahead)
    h.assert_eq[USize](0, same.behind)
    h.assert_eq[USize](1, same.bases.size())
    h.assert_true(same.bases(0)? == tip)
    let equal = saved.commit_range(tip, latest) as Array[ObjectId] val
    h.assert_eq[USize](0, equal.size())
    for missing in [tip; other].values() do
      h.assert_true(saved.compare_history(missing, base) is MissingObject)
      h.assert_true(saved.compare_history(base, missing) is MissingObject)
      h.assert_true(saved.merge_bases(missing, base) is MissingObject)
      h.assert_true(saved.merge_bases(base, missing) is MissingObject)
      h.assert_true(saved.commit_range(missing, base) is MissingObject)
      h.assert_true(saved.commit_range(base, missing) is MissingObject)
    end
    let malformed = ObjectId._create(zero.id)
    h.assert_true(saved.includes(malformed, malformed) as Bool)
    h.assert_true(saved.compare_history(malformed, malformed) is InvalidData)
    h.assert_true(saved.merge_bases(malformed, malformed) is InvalidData)
    h.assert_true(saved.commit_range(malformed, malformed) is InvalidData)
    let wrong = ObjectId._create(blob.id)
    let invalid = ObjectId._create(broken.id)
    h.assert_true(saved.includes(other, other) is MissingObject)
    h.assert_true(saved.compare_history(other, other) is MissingObject)
    h.assert_true(saved.merge_bases(other, other) is MissingObject)
    h.assert_true(saved.commit_range(other, other) is MissingObject)
    h.assert_true(saved.includes(wrong, wrong) is Unsupported)
    h.assert_true(saved.compare_history(wrong, wrong) is Unsupported)
    h.assert_true(saved.merge_bases(wrong, wrong) is Unsupported)
    h.assert_true(saved.commit_range(wrong, wrong) is Unsupported)
    h.assert_true(saved.includes(wrong, base) is Unsupported)
    h.assert_true(saved.includes(invalid, base) is InvalidData)
    h.assert_true(saved.compare_history(wrong, other) is Unsupported)
    h.assert_true(saved.merge_bases(other, wrong) is MissingObject)
    h.assert_true(saved.commit_range(invalid, other) is InvalidData)
    h.assert_true(saved.compare_history(base, invalid) is InvalidData)
    h.assert_true(saved.merge_bases(base, wrong) is Unsupported)
    h.assert_true(saved.commit_range(base, wrong) is Unsupported)
    h.assert_true(saved.reachable_commits(tip) is MissingObject)
    h.assert_true(saved.reachable_commits(other) is MissingObject)
    h.assert_true(saved.reachable_commits(wrong) is Unsupported)
    h.assert_true(saved.reachable_commits(malformed) is InvalidData)
    h.assert_true(saved.reachable_commits(invalid) is InvalidData)

  fun _reachable_errors(
    h: TestHelper,
    tree: _Object,
    root: _Object,
    absent: _Object)
    ?
  =>
    let header: String = "tree " + _Hex(tree.id) + "\n"
    let bad = _Object(4, "object bad\n")?
    let missing = _Object(4, "object " + _Hex(absent.id) + "\n")?
    let short = _Object(1, header + "parent bad\n")?
    let zero = _Object(1, header + "parent " + _Names.zero() + "\n")?
    let text = _Object(1, header + "author bad\n\nparent bad\n")?
    let tags = recover iso Array[_Object] end
    var annotation = root
    while tags.size() < 32 do
      annotation =
        _Object(4, "object " + _Hex(annotation.id) + "\ntype blob\n\n")?
      tags.push(annotation)
    end
    let extra = _Object(4, "object " + _Hex(annotation.id) + "\n")?
    let wrong = _Fixture.commit(tree, [annotation], "annotation parent")?
    let blob = _Object(3, root.body)?
    let child = _Fixture.commit(tree, [blob], "blob parent")?
    tags.push(blob)
    tags.push(child)
    for obj in [root; extra; wrong; bad; missing; short; zero; text].values() do
      tags.push(obj)
    end
    let repo = ReadPack.repository(_WritePack(consume tags)?) as Repository
    for obj in [extra; wrong; child; bad; short; zero].values() do
      let key = ObjectId._create(obj.id)
      h.assert_true(repo.reachable_commits(key) is InvalidData)
    end
    let dangling = ObjectId._create(missing.id)
    h.assert_true(repo.reachable_commits(dangling) is MissingObject)
    for (start, expected) in [(annotation, root); (text, text)].values() do
      let id = ObjectId._create(start.id)
      let ids = repo.reachable_commits(id) as Array[ObjectId] val
      h.assert_eq[USize](1, ids.size())
      h.assert_true(ids(0)? == ObjectId._create(expected.id))
    end
