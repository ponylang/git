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
