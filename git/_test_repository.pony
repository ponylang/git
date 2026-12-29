use "files"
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

class \nodoc\ iso _TestParentBlobs is UnitTest
  fun name(): String => "git/parent-blobs"

  fun apply(h: TestHelper) ? =>
    let plain = _Object(3, "plain")?
    let run = _Object(3, "run")?
    let link = _Object(3, "link")?
    let other = _Object(3, "other")?
    let absent = _Object(3, "absent")?
    let external = _Object(3, "external")?
    let child = _Object(2, "100755 nested\x00" + run.id)?
    let root =
      _Object(
        2,
        "40000 dir\x00" + child.id + "100644 file\x00" + plain.id +
        "120000 link\x00" + link.id + "100644 missing\x00" + absent.id +
        "160000 sub\x00" + external.id)?
    let head = _Fixture.commit(root, [], "parent")?
    let objects: Array[_Object] val =
      recover val [head; root; child; plain; run; link; other; external] end
    let snap = _Fixture.snapshot(head, objects)?
    let files: Array[Put] =
      [ Put("a", plain.body); Put("b", run.body); Put("c", link.body)
        Put("d", other.body); Put("e", other.body); Put("f", absent.body)
        Put("g", external.body)
      ]
    let sent = _publish(h, snap, files)?
    h.assert_false(sent.contains(plain.id))
    h.assert_false(sent.contains(run.id))
    for obj in [link; other; absent; external].values() do
      h.assert_true(sent.contains(obj.id))
    end
    h.assert_eq[USize](6, sent.size())

    let broken = _Object(2, "bad")?
    let old =
      _Object(
        2,
        "100644 a\x00" + plain.id + "100644 b\x00" + child.id +
        "40000 dir\x00" + broken.id + "100644 z\x00" + run.id)?
    let tip = _Fixture.commit(old, [], "bad tree")?
    let lost =
      _Fixture.snapshot(
        tip,
        recover val [old; tip; plain; child; run] end)?
    let bad =
      _Fixture.snapshot(
        tip,
        recover val [old; tip; plain; child; run; broken] end)?
    for source in [lost; bad].values() do
      let keep = [Put("a", plain.body); Put("z", run.body)]
      let pack = _publish(h, source, keep)?
      h.assert_false(pack.contains(plain.id))
      h.assert_true(pack.contains(run.id))
      h.assert_false(_ParentBlobs(source._store(), old.id).contains(child.id))
    end

  fun _publish(h: TestHelper, source: Snapshot, files: Array[Put] box)
    : Map[String, _Object] ?
  =>
    let bot = Signature("A", "a@b", 1)?
    let update = source.replace_all_files(files, bot, "next") as Update
    _Sent(h, source, update)?

primitive \nodoc\ _Sent
  fun apply(h: TestHelper, source: Snapshot, update: Update)
    : Map[String, _Object] ?
  =>
    let ad = _Fixture.ad(source.commit.hex, source.name)
    let push = update.push(ad) as Push
    let packets = _Packets(push.body)
    packets.read()? as String
    h.assert_true(packets.read()? is None)
    let sent = _Pack.read(packets.rest())?
    h.assert_true(sent.contains((update.new_id as ObjectId)._raw()?))
    sent

class \nodoc\ iso _TestParentBounds is UnitTest
  fun name(): String => "git/parent-limits"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "data")?
    let leaf = _Object(2, "100644 path\x00" + blob.id)?
    let root = _Object(2, "40000 dir\x00" + leaf.id)?
    let head = _Fixture.commit(root, [], "parent")?
    let snap =
      _Fixture.snapshot(head, recover val [head; root; leaf; blob] end)?
    let store = snap._store()
    let size = root.body.size() + leaf.body.size()
    h.assert_true(_ParentBlobs(store, root.id, size, 2).contains(blob.id))
    h.assert_false(_ParentBlobs(store, root.id, size - 1, 2).contains(blob.id))
    h.assert_false(_ParentBlobs(store, root.id, size, 1).contains(blob.id))

    let objects = recover iso Array[_Object] end
    objects .> push(blob) .> push(leaf)
    var tree = leaf
    for i in Range[USize].till(1, 64) do
      tree = _Object(2, "40000 dir\x00" + tree.id)?
      objects.push(tree)
    end
    let deep = _Object(2, "40000 dir\x00" + tree.id)?
    let tip = _Fixture.commit(deep, [], "deep")?
    objects .> push(deep) .> push(tip)
    let all = _Fixture.snapshot(tip, consume objects)?._store()
    h.assert_true(_ParentBlobs(all, tree.id).contains(blob.id))
    h.assert_false(_ParentBlobs(all, deep.id).contains(blob.id))

class \nodoc\ iso _TestLocalRefs is UnitTest
  fun name(): String => "git/local-refs"

  fun apply(h: TestHelper) ? =>
    let auth = FileAuth(h.env.root)
    let temp = FilePath.mkdtemp(auth, "tmp.git.")?
    try
      let invalid = FilePath(auth, temp.path + "\x00bad")
      h.assert_true(OpenRepository.refs(invalid) is InvalidRequest)
      h.assert_true(OpenRepository(invalid) is InvalidRequest)
      h.assert_true(OpenRepository.refs(temp) is InvalidData)
      for missing in [FileRead; FileStat; FileLookup].values() do
        let rights = recover val FileCaps .> all() .> unset(missing) end
        let dir = FilePath(auth, temp.path, rights)
        h.assert_true(OpenRepository.refs(dir) is ReadFailed)
        h.assert_true(OpenRepository(dir) is ReadFailed)
      end
    then
      h.assert_true(temp.remove())
    end

class \nodoc\ iso _TestEditBlobs is UnitTest
  fun name(): String => "git/edit-blobs"

  fun apply(h: TestHelper) ? =>
    let source = _Object(3, "draft")?
    let unrelated = _Object(3, "only in another revision")?
    let revised = _Object(3, "edited")?
    let empty = _Object(3, "")?
    let bot = Signature("A", "a@b", 1)?
    let links = _Object(2, "120000 link\x00" + source.id)?
    let linked = _Fixture.commit(links, [], "link")?
    let complete =
      _Fixture.snapshot(linked, recover val [linked; links; source] end)?
    let partial' = _Fixture.snapshot(linked, recover val [linked; links] end)?
    let copy: Array[Edit] = [Remove.symlink("link"); Put("copy", source.body)]
    let reuse = complete.edit(copy, bot, "copy") as Update
    let include = partial'.edit(copy, bot, "copy") as Update
    h.assert_false(_Sent(h, complete, reuse)?.contains(source.id))
    h.assert_true(_Sent(h, partial', include)?.contains(source.id))
    for mode in ["100644"; "100755"].values() do
      let leaf = _Object(2, mode + " note\x00" + source.id)?
      // Map traversal can visit the destination before the source.
      for from in ["a"; "b"].values() do
        let dest = if from == "a" then "b" else "a" end
        let path: String = from + "/note"
        let tree = _Object(2, "40000 " + from + "\x00" + leaf.id)?
        let parent = _Fixture.commit(tree, [], "parent")?
        let original =
          _Fixture.snapshot(
            parent,
            recover val [parent; tree; leaf; source; unrelated] end)?
        let edits: Array[Edit] =
          [ Put(dest + "/copy", source.body)
            Put(dest + "/other", unrelated.body)
            Put(dest + "/first", revised.body)
            Put(dest + "/second", revised.body)
            Remove(path) ]
        let proposal = original.edit(edits, bot, "move") as Update
        let sent = _Sent(h, original, proposal)?
        h.assert_false(sent.contains(source.id))
        h.assert_true(sent.contains(unrelated.id))
        h.assert_true(sent.contains(revised.id))
        h.assert_eq[USize](5, sent.size())
        h.assert_true(
          original.edit([Put(path, source.body)], bot, "same") is NoChanges)

        let missing =
          _Fixture.snapshot(parent, recover val [parent; tree; leaf] end)?
        let fallback = missing.edit(edits, bot, "move") as Update
        h.assert_true(_Sent(h, missing, fallback)?.contains(source.id))
        h.assert_eq[String](
          (proposal.new_id as ObjectId).hex,
          (fallback.new_id as ObjectId).hex)

        let child = _Fixture.commit(tree, [parent], "child")?
        let next =
          _Fixture.snapshot(
            child,
            recover val [parent; child; tree; leaf; source] end)?
        let rotate: Array[Edit] =
          [Put(path, empty.body); Put(dest + "/copy", source.body)]
        let update = next.replay(original, rotate, bot, "rotate") as Update
        let replayed = _Sent(h, next, update)?
        h.assert_false(replayed.contains(source.id))
        h.assert_true(replayed.contains(empty.id))
        h.assert_eq[String](next.commit.hex, (update.old_id as ObjectId).hex)

        let available = next.replay(missing, rotate, bot, "rotate") as Update
        h.assert_false(_Sent(h, next, available)?.contains(source.id))
        let partial =
          _Fixture.snapshot(child, recover val [parent; child; tree; leaf] end)?
        let send = partial.replay(original, rotate, bot, "rotate") as Update
        h.assert_true(_Sent(h, partial, send)?.contains(source.id))
      end
    end
