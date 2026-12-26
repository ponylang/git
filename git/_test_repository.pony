use "pony_test"
use "collections"

class \nodoc\ iso _TestFetchAll is UnitTest
  fun name(): String => "git/fetch-all"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "raw")?
    let tree = _Object(2, "")?
    let head = _Fixture.commit(tree, [], "start")?
    let hex = _Hex(head.id)
    let branch = "refs/heads/main"
    let label' = "refs/tags/raw"
    let hidden = "refs/pull/3/head"
    let other = Discover.upload(_Fixture.ad(hex, hidden)) as Remote
    h.assert_true(other.fetch_all() is MissingRef)
    let ad: String =
      _Packet(hex + " HEAD\x00ofs-delta\n") +
      _Packet(hex + " " + branch + "\n") +
      _Packet(_Hex(blob.id) + " " + label' + "\n") +
      _Packet(_Hex(tree.id) + " " + hidden + "\n") + "0000"
    let remote = Discover.upload(ad) as Remote
    let all = remote.fetch_all() as FetchAll
    let a: String = "want " + hex
    let b: String = "want " + _Hex(blob.id)
    let forward: String = _Packet(a + " ofs-delta\n") + _Packet(b + "\n")
    let reverse: String = _Packet(b + " ofs-delta\n") + _Packet(a + "\n")
    let done = "00000009done\n"
    h.assert_true((all.body == (forward + done)) or
      (all.body == (reverse + done)))
    let list: Array[_Object] val = recover val [head; tree; blob] end
    let data: String = "0008NAK\n" + _WritePack(list)?
    let repo = all.finish(data) as Repository
    h.assert_eq[USize](3, repo.refs.size())
    h.assert_false(repo.refs.contains(hidden))
    h.assert_eq[String](hex, repo.refs("HEAD")?.hex)
    h.assert_eq[String](hex, (repo.snapshot(branch) as Snapshot).tip.hex)
    h.assert_eq[String](_Hex(blob.id), repo.refs(label')?.hex)
    h.assert_true(repo.snapshot(label') is Unsupported)
    let partial_pack = _WritePack(recover val [head; tree] end)?
    h.assert_true(all.finish("0008NAK\n" + partial_pack) is MissingObject)
    h.assert_true(all.finish("0008ACK\n" + _WritePack(list)?) is InvalidData)

class \nodoc\ iso _TestCreateBranch is UnitTest
  fun name(): String => "git/create-branch"

  fun apply(h: TestHelper) ? =>
    let branch = "refs/heads/pages"
    let bot = Signature("CI", "ci@example.org", 42)?
    let file = Put("dir/file", "contents")
    for invalid in ["pages"; "refs/tags/wrong"; "refs/heads/.."].values() do
      h.assert_true(CreateBranch(invalid, [], bot, "x") is InvalidRequest)
    end
    h.assert_true(CreateBranch(branch, [], bot, "") is InvalidRequest)
    h.assert_true(CreateBranch(branch, [], bot, "x\x00y") is InvalidRequest)
    // One shared directory entry, two file entries and two bytes of data.
    let bytes: USize = (27 + 1) + (2 * (28 + 1)) + 2
    let exact: _Changes = _Changes(bytes)
    exact.add(Put("d/x", "a"), true)?
    exact.add(Put("d/y", "b"), true)?
    // Exhaust the budget on the final payload, then on its tree entry.
    for budget in [bytes - 1; bytes - 2].values() do
      let short: _Changes = _Changes(budget)
      short.add(Put("d/x", "a"), true)?
      try
        short.add(Put("d/y", "b"), true)?
        h.fail("Accepted oversized initial file set")
      end
    end
    let many: _Changes = _Changes
    for i in Range[USize].till(0, 100_000) do
      many.add(Put("full/" + i.string(), ""), true)?
    end
    try
      many.add(Put("full/extra", ""), true)?
      h.fail("Accepted too many entries in one directory")
    end
    many.add(Put("sibling/extra", ""), true)?
    let duplicate = CreateBranch(branch, [file; file], bot, "x")
    h.assert_true(duplicate is InvalidRequest)
    let clash = CreateBranch(branch, [file; Put("dir", "")], bot, "x")
    h.assert_true(clash is InvalidRequest)
    let creation = CreateBranch(branch, [], bot, "first\n") as Update
    let empty = _Object(2, "")?
    let expected: String =
      "tree " + _Hex(empty.id) + "\nauthor CI <ci@example.org> 42 +0000\n" +
      "committer CI <ci@example.org> 42 +0000\n\nfirst\n"
    let hex = _Hex(_Object(1, expected)?.id)
    h.assert_true(creation.old_id is None)
    h.assert_eq[String](hex, (creation.new_id as ObjectId).hex)
    h.assert_true(creation.push(_Fixture.ad(hex, branch)) is StaleRef)
    let ad = _Fixture.ad(_Names.zero(), "capabilities^{}")
    let push = creation.push(ad) as Push
    h.assert_eq[String](_Names.zero(), push.body.trim(4, 44))

class \nodoc\ iso _TestReplaceFiles is UnitTest
  fun name(): String => "git/replace-files"

  fun apply(h: TestHelper) ? =>
    let bot = Signature("A", "a@b", 1)?
    let file = Put("index", "new")
    let blob = _Object(3, file.data)?
    let empty = _Object(2, "")?
    let submodule = _Fixture.commit(empty, [], "external")?
    let previous: String =
      "100755 index\x00" + blob.id + "120000 link\x00" + blob.id +
      "160000 sub\x00" + submodule.id
    let executable = _Object(2, previous)?
    let regular = _Object(2, "100644 index\x00" + blob.id)?
    let head = _Fixture.commit(executable, [], "original")?
    let objects: Array[_Object] val = recover val [head; executable; blob] end
    let source = _Fixture.snapshot(head, objects)?
    let update = source.replace_all_files([file], bot, "site") as Update
    let expected = _Fixture.commit(regular, [head], "site")?
    h.assert_eq[String](_Hex(expected.id), (update.new_id as ObjectId).hex)
    h.assert_eq[String](_Hex(head.id), (update.old_id as ObjectId).hex)
    h.assert_eq[String](source.name, update.name)
    h.assert_true(update.push(_Fixture.ad(_Hex(expected.id))) is StaleRef)
    let same = _Fixture.snapshot(expected, recover val [expected; regular] end)?
    h.assert_true(same.replace_all_files([file], bot, "again") is NoChanges)
    let clear = source.replace_all_files([], bot, "clear") as Update
    let gone = _Fixture.commit(empty, [head], "clear")?
    h.assert_eq[String](_Hex(gone.id), (clear.new_id as ObjectId).hex)
    let blank = _Fixture.snapshot(gone, recover val [gone; empty] end)?
    h.assert_true(blank.replace_all_files([], bot, "again") is NoChanges)

    h.assert_true(source.replace_all_files([file], bot, "") is InvalidRequest)
    h.assert_true(source.replace_all_files([], bot, "x\x00y") is InvalidRequest)
    let duplicate = source.replace_all_files([file; file], bot, "x")
    h.assert_true(duplicate is InvalidRequest)
    let conflict =
      source.replace_all_files([Put("index/x", ""); file], bot, "x")
    h.assert_true(conflict is InvalidRequest)
    let pack = _WritePack(objects)?
    for ref_name in ["HEAD"; "refs/tags/site"].values() do
      let ad = _Fixture.ad(source.commit.hex, ref_name)
      let remote = Discover.upload(ad) as Remote
      let fetch = remote.fetch(ref_name) as Fetch
      let snap = fetch.finish("0008NAK\n" + pack) as Snapshot
      h.assert_true(snap.replace_all_files([file], bot, "x") is InvalidRequest)
    end
