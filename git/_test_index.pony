use "collections"
use "files"
use "pony_test"

primitive \nodoc\ _IndexFixture
  fun word(n: USize): String =>
    recover val
      String(4)
        .> push((n >> 24).u8())
        .> push((n >> 16).u8())
        .> push((n >> 8).u8())
        .> push(n.u8())
    end

  fun index(
    ids: Array[String] box,
    offsets: Array[USize] box,
    checks: Array[U32] box,
    trailer: String)
    : String ?
  =>
    let out = recover iso String .> push(255) .> append("tOc") end
    out.append(word(2))
    var n: USize = 0
    for bucket in Range[USize].till(0, 256) do
      while (n < ids.size()) and (ids(n)?(0)?.usize() == bucket) do
        n = n + 1
      end
      out.append(word(n))
    end
    for id in ids.values() do out.append(id) end
    for check in checks.values() do out.append(word(check.usize())) end
    for pos in offsets.values() do out.append(word(pos)) end
    out.append(trailer)
    let body: String = consume out
    body + _Sha1(body)?

  fun write(dir: FilePath, path: String, data: String) ? =>
    let file = CreateFile(dir.join(path)?) as File
    let ok = file.write(data)
    file.dispose()
    if not ok or (file.errno() isnt FileOK) then error end

  fun pack(
    dir: FilePath,
    objects: Array[_Object] box,
    records: Array[String] box)
    : USize ?
  =>
    let body = _WritePack.header(objects.size())
    let ids = Array[String]
    let offsets = Array[USize]
    let checks = Array[U32]
    let crc = _Crc32
    for (i, obj) in objects.pairs() do
      var row: USize = 0
      while (row < ids.size()) and (ids(row)? < obj.id) do row = row + 1 end
      ids.insert(row, obj.id)?
      offsets.insert(row, body.size())?
      checks.insert(row, crc(records(i)?)?)?
      body.append(records(i)?)
    end
    let trailer = _Sha1(body)?
    let path = "objects/pack/pack-" + _Hex(trailer)
    write(dir, path + ".pack", body + trailer)?
    write(dir, path + ".idx", index(ids, offsets, checks, trailer)?)?
    body.size() - 12

class \nodoc\ iso _TestIndex is UnitTest
  fun name(): String => "git/index"

  fun apply(h: TestHelper) ? =>
    let crc = _Crc32
    h.assert_eq[U32](0, crc("")?)
    h.assert_eq[U32](0xcbf43926, crc("123456789")?)
    h.assert_eq[U32](0xac616edf, crc(_Hex.decode("ff0080")?)?)
    let prefix = _Hex.decode(_Names.zero())?.trim(0, 19)
    let a: String = prefix + "\x00"
    let b: String = prefix + _Hex.decode("fe")?
    let c: String = _Hex.decode("ff")? + prefix
    let header: String = "PACK" + _IndexFixture.word(2) + _IndexFixture.word(3)
    let data = _IndexFixture.index([a; b; c], [24; 29; 12], [1; 2; 3], a)?
    let idx = _Index(data, header, a, 58, _Hex(a)) as _PackIndex
    h.assert_eq[USize](24, idx.find(a)? as USize)
    h.assert_eq[USize](29, idx.find(b)? as USize)
    h.assert_eq[USize](12, idx.find(c)? as USize)
    h.assert_true(idx.find(prefix + _Hex.decode("80")?)? is None)
    h.assert_true(idx.find(c.trim(0, 19) + "\x01")? is None)
    (let length, let id, let check) = idx.record(29)?
    h.assert_eq[USize](9, length)
    h.assert_eq[String](b, id)
    h.assert_eq[U32](2, check)
    try
      idx.record(25)?
      h.fail("Accepted a position inside a record")
    end
    for ids in [[b; a; c]; [a; a; c]].values() do
      let invalid = _IndexFixture.index(ids, [24; 29; 12], [1; 2; 3], a)?
      h.assert_true(_Index(invalid, header, a, 58, _Hex(a)) is InvalidData)
    end
    let dir = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
    try
      _IndexFixture.write(dir, "short", "PACK01234567x")?
      let path = dir.join("short")?
      let pack = _IndexedPack(OpenFile(path) as File, idx)
      h.assert_true(pack.find(c, _Budget, crc) is ReadFailed)
      pack.dispose()
      ifdef linux and lp64 then
        let input = OpenFile(path) as File
        try
          _PackRange(input, USize.max_value(), 1)?
          h.fail("Accepted a negative seek")
        else
          h.assert_true(input.errno() isnt FileOK)
        then
          input.dispose()
        end
      end
    else
      error
    then
      h.assert_true(dir.remove())
    end
    h.assert_true(_Index.check_size(31) is InvalidData)
    h.assert_true(_Index.check_size(32) is None)
    h.assert_true(_Index.check_size(0x7fff_ffff) is None)
    h.assert_true(_Index.check_size(0x8000_0000) is Unsupported)

class \nodoc\ iso _TestIndexedAccess is UnitTest
  fun name(): String => "git/indexed-access"

  fun apply(h: TestHelper) ? =>
    let auth = FileAuth(h.env.root)
    let temp = FilePath.mkdtemp(auth, "tmp.git.")?
    try
      let invalid = FilePath(auth, temp.path + "\x00bad")
      let hex = _Names.zero()
      h.assert_true(
        OpenRepository.nearest_first_parent_tags(invalid, "HEAD") is
          InvalidRequest)
      h.assert_true(OpenRepository.snapshot(invalid, "HEAD") is InvalidRequest)
      h.assert_true(OpenRepository.at_id(invalid, hex) is InvalidRequest)
      h.assert_true(OpenRepository.at_id(temp, "abc") is InvalidRequest)
      let blob = ObjectId.from_body(BlobKind, "test")?
      h.assert_true(OpenRepository.read_objects(temp, [blob]) is ReadFailed)
      h.assert_true(temp.join("objects")?.mkdir())
      h.assert_true(OpenRepository.at_id(temp, hex) is MissingObject)
      for missing in [FileRead; FileStat; FileLookup; FileSeek].values() do
        let rights = recover val FileCaps .> all() .> unset(missing) end
        let dir = FilePath(auth, temp.path, rights)
        h.assert_true(
          OpenRepository.nearest_first_parent_tags(dir, "HEAD") is ReadFailed)
        h.assert_true(OpenRepository.snapshot(dir, "HEAD") is ReadFailed)
        h.assert_true(OpenRepository.at_id(dir, hex) is ReadFailed)
        h.assert_true(OpenRepository.matching_ids(dir, "ffff") is ReadFailed)
        h.assert_true(OpenRepository.matching_ids(dir, "abc") is InvalidRequest)
        h.assert_true(OpenRepository.file(dir, "HEAD", "a") is ReadFailed)
        let id = ObjectId._from_hex(hex)?
        let many = Array[ObjectId].init(id, 1_001)
        h.assert_true(OpenRepository.read_objects(dir, many) is InvalidRequest)
        h.assert_true(OpenRepository.read_objects(dir, [id]) is ReadFailed)
        let empty = OpenRepository.read_objects(dir, []) as Array[GitObject] val
        h.assert_eq[USize](0, empty.size())
        for n in [as USize: 0; 3; 41; USize.max_value()].values() do
          h.assert_true(OpenRepository.short_id(dir, id, n) is InvalidRequest)
        end
        for n in [as USize: 4; 7; 40].values() do
          h.assert_true(OpenRepository.short_id(dir, id, n) is ReadFailed)
        end
        h.assert_true(OpenRepository.file(dir, id, "a") is ReadFailed)
        h.assert_true(OpenRepository.diff_trees(dir, None, None) is ReadFailed)
        h.assert_true(OpenRepository.diff_trees(dir, id, id) is ReadFailed)
        h.assert_true(OpenRepository.peel_object(dir, id) is ReadFailed)
        h.assert_true(OpenRepository.leaves(dir, id) is ReadFailed)
        h.assert_true(OpenRepository.tree_leaves(dir, id) is ReadFailed)
        h.assert_true(OpenRepository.tree_entries(dir, id) is ReadFailed)
        h.assert_true(
          OpenRepository.lookup_tree_entry(dir, id, "a") is ReadFailed)
        h.assert_true(OpenRepository.tree_file(dir, id, "a") is ReadFailed)
        let denied = OpenRepository.lookup_entry(dir, id, "a")
        h.assert_true(denied is ReadFailed)
        h.assert_true(OpenRepository.includes(dir, id, id) is ReadFailed)
        h.assert_true(OpenRepository.reachable_commits(dir, id) is ReadFailed)
        h.assert_true(OpenRepository.diff(dir, id, id) is ReadFailed)
        h.assert_true(OpenRepository.merge_bases(dir, id, id) is ReadFailed)
        h.assert_true(OpenRepository.additions(dir, "HEAD") is ReadFailed)
        for n in [as USize: 0; 1_001].values() do
          let invalid_page = OpenRepository.path_history(dir, id, "a", n)
          h.assert_true(invalid_page is InvalidRequest)
        end
        let page = OpenRepository.path_history(dir, id, "a", 1)
        h.assert_true(page is ReadFailed)
        let out = temp.join("never")?
        let result = OpenRepository.export_directory(dir, id, "a", out)
        ifdef linux then h.assert_true(result is ReadFailed)
        else h.assert_true(result is Unsupported)
        end
        h.assert_false(out.exists())
      end
    else
      error
    then
      h.assert_true(temp.remove())
    end

class \nodoc\ iso _TestIndexedTree is UnitTest
  fun name(): String => "git/indexed-tree"

  fun apply(h: TestHelper) ? =>
    let dir = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
    try
      _exercise(h, dir)?
    else
      error
    then
      h.assert_true(dir.remove())
    end

  fun _exercise(h: TestHelper, dir: FilePath) ? =>
    h.assert_true(dir.join("objects/pack")?.mkdir())
    h.assert_true(dir.join("refs/heads")?.mkdir())
    h.assert_true(dir.join("refs/tags")?.mkdir())
    let base = _Object(3, "abc")?
    let file = _Object(3, "abcd")?
    let other = _Object(3, "abce")?
    let child = _Object(2, "100755 run\x00" + file.id)?
    let entries: String =
      "40000 a\x00" + child.id + "40000 b\x00" + child.id +
      "100644 c\x00" + other.id + "120000 link\x00" + file.id +
      "160000 module\x00" + _Hex.decode(_Names.zero())?
    let tree = _Object(2, entries)?
    let parent = _Fixture.commit(child, [], "old")?
    let tip =
      _Object(
        1,
        "tree " + _Hex(tree.id) + "\nparent " + _Hex(parent.id) + "\n\nnew")?
    let annotation =
      _Object(4, "object " + _Hex(tip.id) + "\ntype commit\ntag v\n\n")?
    let hex = _Hex(tip.id)
    let id = ObjectId._create(tip.id)
    let branch = "refs/heads/main"
    _IndexFixture.write(dir, "HEAD", "ref: " + branch + "\n")?
    _IndexFixture.write(dir, branch, hex + "\n")?
    _IndexFixture.write(dir, "refs/tags/v", _Hex(annotation.id) + "\n")?

    // Two REF deltas share a base that the snapshot must not expose.
    let prefix: String = "v" + base.id
    let code: String = _Hex.decode("0304900301")?
    let records: Array[String] =
      [ prefix + _Zlib.store(code + "d")
        "3" + _Zlib.store(base.body)
        prefix + _Zlib.store(code + "e") ]
    let packed = _IndexFixture.pack(dir, [file; base; other], records)?
    // The tip needs its parent to decode, but the snapshot omits it.
    let head = _WritePack(recover val [parent] end)?
    let record = head.trim(12, head.size() - 20)
    let n = tip.body.size().u8()
    h.assert_true((parent.body.size() < 128) and (tip.body.size() < 128))
    let delta: String =
      String.from_array([parent.body.size().u8(); n; n]) + tip.body
    let size = delta.size().u8()
    let start: String = String.from_array([0xf0 or (size and 15); size >> 4])
    let ref_delta: String = start + parent.id + _Zlib.store(delta)
    let second = _IndexFixture.pack(dir, [tip; parent], [ref_delta; record])?
    var encoded = packed + second
    var decoded = tip.body.size() + delta.size() + parent.body.size() +
      3 + (2 * (6 + 4))
    for obj in [tree; child; annotation].values() do
      let kind = if obj.kind == 2 then "tree" else "tag" end
      let data: String = kind + " " + obj.body.size().string() +
        "\x00" + obj.body
      let key = _Hex(obj.id)
      let path: String = "objects/" + key.trim(0, 2)
      h.assert_true(dir.join(path)?.mkdir())
      let bytes = _Zlib.store(data)
      _IndexFixture.write(dir, path + "/" + key.trim(2), bytes)?
      if obj.kind == 2 then
        encoded = encoded + bytes.size()
        decoded = decoded + data.size()
      end
    end

    _batch(h, dir, tip, parent, annotation)?
    let exact = _Budget(decoded, encoded, 7, 7)
    let index_bytes: USize = (2 * 1072) + (5 * 28)
    h.assert_true(_read(dir, id, exact, 6, index_bytes)?)
    _closed(h, dir)?
    h.assert_false(_read(dir, id, _Budget, 6, index_bytes - 1)?)
    _closed(h, dir)?
    h.assert_eq[USize](0, exact.decoded)
    h.assert_eq[USize](0, exact.encoded)
    h.assert_eq[USize](0, exact.objects)
    h.assert_eq[USize](0, exact.streams.remaining())
    for short in
      [ _Budget(decoded - 1); _Budget(where compressed = encoded - 1)
        _Budget(where count = 6); _Budget(where blocks = 6) ].values()
    do
      h.assert_false(_read(dir, id, short, 6)?)
    end
    h.assert_false(_read(dir, id, _Budget, 5)?)
    _closed(h, dir)?

    let author = Signature("Bot", "a@b", 1)?
    let edits: Array[Edit] = [Put("a/run", "changed")]
    let named = OpenRepository.snapshot(dir, branch) as Snapshot
    let update = named.edit(edits, author, "x") as Update
    h.assert_eq[String](hex, (update.old_id as ObjectId).hex)
    let tagged = OpenRepository.snapshot(dir, "refs/tags/v") as Snapshot
    h.assert_eq[String](_Hex(annotation.id), tagged.tip.hex)
    h.assert_eq[String](hex, tagged.commit.hex)
    h.assert_true(tagged.tag_ref() isnt InvalidRequest)
    let pin = OpenRepository.at_id(dir, _Hex(annotation.id)) as Snapshot
    let current = OpenRepository.snapshot(dir, "HEAD") as Snapshot
    for s in [pin; current; tagged].values() do
      h.assert_true(s.edit(edits, author, "x") is InvalidRequest)
    end
    h.assert_eq[String]("", pin.name)
    h.assert_eq[String](hex, pin.commit.hex)
    h.assert_true(current.includes(id) as Bool)
    let old = ObjectId._create(parent.id)
    h.assert_true(current.includes(old) is MissingObject)
    h.assert_true(current.additions() is MissingObject)
    let repo = OpenRepository(dir) as Repository
    let full = repo.snapshot("HEAD") as Snapshot
    let release = repo.snapshot("refs/tags/v") as Snapshot
    h.assert_true(full.includes(old) as Bool)
    let entry = Entry._create("old", "100644", base.id)
    h.assert_eq[String]("abc", full.blob(entry) as String)
    h.assert_true(current.blob(entry) is MissingObject)
    let key_base = _Hex(base.id)
    let base_id = ObjectId._create(base.id)
    h.assert_true(current.short_id(base_id) is MissingObject)
    h.assert_eq[String](key_base.trim(0, 7), full.short_id(base_id) as String)
    h.assert_eq[String](
      key_base.trim(0, 7), OpenRepository.short_id(dir, base_id) as String)
    _closed(h, dir)?
    let present = full.matching_ids(key_base) as Array[ObjectId] val
    let absent = current.matching_ids(key_base) as Array[ObjectId] val
    h.assert_eq[USize](0, absent.size())
    h.assert_eq[USize](1, present.size())
    h.assert_eq[String](key_base, present(0)?.hex)

    let annotation_id = ObjectId._create(annotation.id)
    h.assert_true(current.reachable_commits() is MissingObject)
    _IndexFixture.write(dir, "shallow", hex + "\n")?
    let walk = _store(dir, _Budget(where count = 3))?
    let histories =
      [
        full.reachable_commits()
        release.reachable_commits()
        OpenRepository.reachable_commits(dir, "HEAD")
        OpenRepository.reachable_commits(dir, "refs/tags/v")
        OpenRepository.reachable_commits(dir, annotation_id)
        walk.reachable_commits(annotation_id)
      ]
    for result in histories.values() do
      let found = result as Array[ObjectId] val
      h.assert_eq[USize](2, found.size())
      h.assert_true(id == found(0)?)
      h.assert_true(old == found(1)?)
    end
    _closed(h, dir)?
    h.assert_true(dir.join("shallow")?.remove())
    for key in [hex; "refs/heads/absent"].values() do
      h.assert_true(OpenRepository.reachable_commits(dir, key) is MissingRef)
    end
    let few = _store(dir, _Budget(where count = 2))?
    h.assert_true(few.reachable_commits(annotation_id) is InvalidData)
    _closed(h, dir)?

    // One loose tag, the packed commit and its delta base.
    let chain = _store(dir, _Budget(where count = 3))?
    let peeled = chain.peel_object(annotation_id) as GitObject
    h.assert_true(id == peeled.id)
    _closed(h, dir)?
    let tag_budget = _store(dir, _Budget(where count = 3))?
    h.assert_true(
      tag_budget.nearest_first_parent_tags(repo.refs, old, false) is None)
    _closed(h, dir)?
    let short_tags = _store(dir, _Budget(where count = 2))?
    h.assert_true(
      short_tags.nearest_first_parent_tags(repo.refs, old, false) is
        InvalidData)
    _closed(h, dir)?
    let short_chain = _store(dir, _Budget(where count = 2))?
    h.assert_true(short_chain.peel_object(annotation_id) is InvalidData)
    _closed(h, dir)?

    // The packed tip uses its parent as a delta base. Count it once.
    let two = _store(dir, _Budget(where count = 2))?
    h.assert_true(two.includes(id, old) as Bool)
    let one = _store(dir, _Budget(where count = 1))?
    h.assert_true(one.includes(id, old) is InvalidData)
    let enough = _store(dir, _Budget(where count = 2))?
    let counts = enough.compare_history(old, id) as HistoryComparison
    let bases = counts.bases
    h.assert_eq[USize](0, counts.ahead)
    h.assert_eq[USize](1, counts.behind)
    h.assert_eq[USize](1, bases.size())
    h.assert_true(old == bases(0)?)
    _closed(h, dir)?
    let short_bases = _store(dir, _Budget(where count = 1))?
    h.assert_true(short_bases.compare_history(id, old) is InvalidData)
    _closed(h, dir)?
    // Each root fits a one-object budget when read alone.
    let unrelated = _Fixture.commit(child, [], "unrelated")?
    let raw: String =
      "commit " + unrelated.body.size().string() + "\x00" + unrelated.body
    let root_key = _Hex(unrelated.id)
    let prefix_dir: String = "objects/" + root_key.trim(0, 2)
    h.assert_true(dir.join(prefix_dir)?.mkdir())
    let object_path: String = prefix_dir + "/" + root_key.trim(2)
    _IndexFixture.write(dir, object_path, _Zlib.store(raw))?
    let other_id = ObjectId._create(unrelated.id)
    let roots = _store(dir, _Budget(where count = 2))?
    let distinct = roots.compare_history(old, other_id) as HistoryComparison
    let empty = distinct.bases
    h.assert_eq[USize](1, distinct.ahead)
    h.assert_eq[USize](1, distinct.behind)
    h.assert_eq[USize](0, empty.size())
    let single = _store(dir, _Budget(where count = 1))?
    h.assert_true(single.compare_history(old, other_id) is InvalidData)
    _closed(h, dir)?
    // The commit, its delta base and both trees fit without the blobs.
    let listing = _store(dir, _Budget(where count = 4))?
    let leaves = listing.leaves(id) as Array[TreeLeaf]
    h.assert_eq[USize](5, leaves.size())
    _closed(h, dir)?
    let short_listing = _store(dir, _Budget(where count = 3))?
    h.assert_true(short_listing.leaves(id) is InvalidData)
    _closed(h, dir)?
    // The commit, its delta base and the two trees on the path.
    let exact_entry = _store(dir, _Budget(where count = 4))?
    let item = exact_entry.read_entry(id, "a/run") as Entry
    h.assert_eq[String]("run", item.name)
    h.assert_eq[String](_Hex(file.id), item.id.hex)
    _closed(h, dir)?
    let short_entry = _store(dir, _Budget(where count = 3))?
    h.assert_true(short_entry.read_entry(id, "a/run") is InvalidData)
    _closed(h, dir)?
    // The comparison also needs both loose trees.
    let four = _store(dir, _Budget(where count = 4))?
    h.assert_eq[USize](5, (four.additions(id, "") as Array[Addition]).size())
    let three = _store(dir, _Budget(where count = 3))?
    h.assert_true(three.additions(id, "") is InvalidData)
    _closed(h, dir)?

    let sub = ObjectId._create(child.id)
    let top = ObjectId._create(tree.id)
    _tree_reads(h, dir, top)?
    for pair in [(sub, top); (top, sub)].values() do
      (let src, let dst) = pair
      let both_trees = _store(dir, _Budget(where count = 2))?
      let tree_changes = both_trees.diff_trees(src, dst) as Array[TreeChange]
      h.assert_eq[USize](6, tree_changes.size())
      _closed(h, dir)?
      let short = _store(dir, _Budget(where count = 1))?
      h.assert_true(short.diff_trees(src, dst) is InvalidData)
      _closed(h, dir)?
    end

    for pair in [(old, id); (id, old)].values() do
      (let start_id, let end_id) = pair
      let exact_diff = _store(dir, _Budget(where count = 4))?
      let changes = exact_diff.diff(start_id, end_id) as Array[TreeChange]
      h.assert_eq[USize](6, changes.size())
      _closed(h, dir)?
      let short_diff = _store(dir, _Budget(where count = 3))?
      h.assert_true(short_diff.diff(start_id, end_id) is InvalidData)
      _closed(h, dir)?
    end

    h.assert_true(OpenRepository.includes(dir, "HEAD", old) as Bool)
    h.assert_true(OpenRepository.includes(dir, annotation_id, id) as Bool)
    h.assert_false(OpenRepository.includes(dir, old, id) as Bool)
    _Added.paths(h, OpenRepository.additions(dir, id, "a"), ["a/run"])?
    _Added.paths(h, OpenRepository.additions(dir, old), ["run"])?
    _Added.paths(
      h,
      OpenRepository.additions(dir, "refs/tags/v"),
      ["a/run"; "b/run"; "c"; "link"; "module"])?
    _closed(h, dir)?
    h.assert_eq[String]("abcd", OpenRepository.file(dir, id, "a/run") as String)
    h.assert_eq[String](
      "abce", OpenRepository.file(dir, annotation_id, "c") as String)
    h.assert_eq[String](
      "abcd", OpenRepository.file(dir, "refs/tags/v", "b/run") as String)
    for path in ["a"; "link"; "module"; "c/run"; "a/../c"; ""].values() do
      h.assert_true(OpenRepository.file(dir, branch, path) is InvalidRequest)
    end
    h.assert_true(OpenRepository.file(dir, "HEAD", "a/lost") is MissingPath)
    h.assert_true(OpenRepository.file(dir, hex, "a/run") is MissingRef)
    _closed(h, dir)?

    ifdef linux then
      _export_selected(h, dir, id, annotation_id, old)?
    end

    let names = _store(dir, _Budget)?.matching_ids(_Matches(hex, 1)?)
    let ids = names as Array[ObjectId] val
    h.assert_eq[USize](1, ids.size())
    h.assert_eq[String](hex, ids(0)?.hex)
    _closed(h, dir)?
    let overflow = _store(dir, _Budget)?.matching_ids(_Matches(hex, 0)?)
    h.assert_true(overflow is InvalidData)
    _closed(h, dir)?

    _IndexFixture.write(dir, "objects/ff", "bad")?
    h.assert_true(OpenRepository.matching_ids(dir, "ff00") is ReadFailed)
    let absent_id = ObjectId.from_hex("ff" + _Names.zero().trim(2))?
    h.assert_true(OpenRepository.short_id(dir, absent_id) is ReadFailed)
    _closed(h, dir)?
    h.assert_true(dir.join("objects/ff")?.remove())

    // Fail on the second index while the first pack is still open.
    let packs = dir.join("objects/pack")?
    var last = ""
    for key in _Local(dir)._list(packs)?.values() do
      if _Suffix(key, ".idx") and (key > last) then last = key end
    end
    _IndexFixture.write(packs, last, "bad")?
    let broken = OpenRepository.read_objects(dir, [annotation_id])
    h.assert_true(broken is InvalidData)
    _closed(h, dir)?
    h.assert_true(OpenRepository.at_id(dir, hex) is InvalidData)
    h.assert_true(OpenRepository.peel_object(dir, annotation_id) is InvalidData)
    h.assert_true(OpenRepository.lookup_entry(dir, id, "a") is InvalidData)
    h.assert_true(OpenRepository.matching_ids(dir, hex) is InvalidData)
    h.assert_true(OpenRepository.short_id(dir, id) is InvalidData)
    h.assert_true(OpenRepository.file(dir, id, "a/run") is InvalidData)
    h.assert_true(OpenRepository.includes(dir, id, old) is InvalidData)
    h.assert_true(OpenRepository.reachable_commits(dir, id) is InvalidData)
    h.assert_true(OpenRepository.diff_trees(dir, None, None) is InvalidData)
    h.assert_true(OpenRepository.diff_trees(dir, sub, sub) is InvalidData)
    h.assert_true(OpenRepository.diff(dir, old, id) is InvalidData)
    h.assert_true(OpenRepository.merge_bases(dir, old, id) is InvalidData)
    h.assert_true(
      OpenRepository.nearest_first_parent_tags(dir, old) is InvalidData)
    h.assert_true(OpenRepository.additions(dir, id) is InvalidData)
    h.assert_true(OpenRepository.leaves(dir, id) is InvalidData)
    h.assert_true(OpenRepository.tree_leaves(dir, top) is InvalidData)
    h.assert_true(OpenRepository.tree_entries(dir, top) is InvalidData)
    h.assert_true(
      OpenRepository.lookup_tree_entry(dir, top, "a") is InvalidData)
    h.assert_true(OpenRepository.tree_file(dir, top, "a/run") is InvalidData)
    let page = OpenRepository.path_history(dir, id, "a/run", 1)
    h.assert_true(page is InvalidData)
    ifdef linux then
      let out = dir.join("never")?
      let result = OpenRepository.export_directory(dir, id, "a", out)
      h.assert_true(result is InvalidData)
      h.assert_false(out.exists())
    end
    _closed(h, dir)?
    h.assert_true(dir.join("objects")?.remove())
    for view in [tagged; release].values() do
      let bytes = view.pack_bytes() as String
      let copy = ReadPack(bytes, hex) as Snapshot
      h.assert_eq[USize](5, copy._store().size())
      for obj in [tip; tree; child; file; other].values() do
        h.assert_true(copy._store().contains(obj.id))
      end
      h.assert_eq[String]("abcd", copy.file("a/run") as String)
      h.assert_eq[String]("abcd", copy.file("b/run") as String)
    end
    h.assert_eq[String]("abcd", named.file("a/run") as String)
    h.assert_eq[String]("abcd", named.file("b/run") as String)
    h.assert_eq[String]("abce", named.file("c") as String)
    h.assert_true(named.file("link") is InvalidRequest)
    h.assert_true(named.file("module") is InvalidRequest)
    ifdef linux then
      h.assert_true(named.export_to(dir.join("all")?) is Unsupported)
      h.assert_true(named.export_directory("b", dir.join("only")?) is None)
    end

  fun _tree_reads(h: TestHelper, dir: FilePath, root: ObjectId) ? =>
    let one = _store(dir, _Budget(where count = 1))?
    let entries = one.tree_entries(root, "") as Array[Entry] val
    h.assert_eq[USize](5, entries.size())
    _closed(h, dir)?
    let none = _store(dir, _Budget(where count = 0))?
    h.assert_true(none.tree_entries(root, "") is InvalidData)
    _closed(h, dir)?
    let two = _store(dir, _Budget(where count = 2))?
    let nested = two.tree_entries(root, "a") as Array[Entry] val
    h.assert_eq[String]("run", nested(0)?.name)
    _closed(h, dir)?
    let short = _store(dir, _Budget(where count = 1))?
    h.assert_true(short.tree_entries(root, "a") is InvalidData)
    _closed(h, dir)?
    let lookup = _store(dir, _Budget(where count = 2))?
    let item = lookup.lookup_tree_entry(root, "a/run") as Entry
    h.assert_eq[String]("run", item.name)
    _closed(h, dir)?
    let few = _store(dir, _Budget(where count = 1))?
    h.assert_true(few.lookup_tree_entry(root, "a/run") is InvalidData)
    _closed(h, dir)?

    // Two directory visits share one decoded child.
    let recursive = _store(dir, _Budget(where count = 2))?
    let leaves = recursive.tree_leaves(root) as Array[TreeLeaf]
    h.assert_eq[USize](5, leaves.size())
    h.assert_eq[String]("a/run", leaves(0)?.path)
    h.assert_eq[String]("b/run", leaves(1)?.path)
    _closed(h, dir)?
    let partial = _store(dir, _Budget(where count = 1))?
    h.assert_true(partial.tree_leaves(root) is InvalidData)
    _closed(h, dir)?

    // File contents also need the blob and its delta base.
    let four = _store(dir, _Budget(where count = 4))?
    h.assert_eq[String]("abcd", four.tree_file(root, "a/run") as String)
    _closed(h, dir)?
    let three = _store(dir, _Budget(where count = 3))?
    h.assert_true(three.tree_file(root, "a/run") is InvalidData)
    _closed(h, dir)?

  fun _export_selected(
    h: TestHelper,
    dir: FilePath,
    tip: ObjectId,
    annotation: ObjectId,
    parent: ObjectId)
    ?
  =>
    let auth = FileAuth(h.env.root)
    let dest = FilePath.mkdtemp(auth, "tmp.export.")?
    try
      let out = dest.join("selected")?
      let rights = recover val FileCaps .> all() .> unset(FileChmod) end
      let limited = dest.join("selected", rights)?
      let denied = OpenRepository.export_directory(dir, tip, "a", limited)
      h.assert_true(denied is ExportFailed)
      h.assert_false(out.exists())
      _closed(h, dir)?
      // Two commits, two trees and the blob with its delta base.
      let short = _store(dir, _Budget(where count = 5))?
      h.assert_true(short.export_directory(tip, "a", out) is InvalidData)
      h.assert_false(out.exists())
      _closed(h, dir)?
      let exact = _store(dir, _Budget(where count = 6))?
      h.assert_true(exact.export_directory(tip, "a", out) is None)
      h.assert_true(out.join("run")?.exists())
      _closed(h, dir)?
      let other = dest.join("other")?
      let absent = OpenRepository.export_directory(dir, parent, "b", other)
      h.assert_true(absent is MissingPath)
      h.assert_false(other.exists())
      _closed(h, dir)?
      let via_tag = OpenRepository.export_directory(dir, annotation, "b", other)
      h.assert_true(via_tag is None)
      h.assert_true(other.join("run")?.exists())
      _closed(h, dir)?
    else
      error
    then
      h.assert_true(dest.remove())
    end

  fun _batch(
    h: TestHelper,
    dir: FilePath,
    tip: _Object,
    parent: _Object,
    annotation: _Object)
    ?
  =>
    let id = ObjectId._create(tip.id)
    let old = ObjectId._create(parent.id)
    let marker = ObjectId._create(annotation.id)
    let items = OpenRepository.read_objects(dir, [id; old; marker; id])
      as Array[GitObject] val
    h.assert_eq[USize](4, items.size())
    h.assert_eq[String](tip.body, items(0)?.body)
    h.assert_eq[String](parent.body, items(1)?.body)
    h.assert_true(items(2)?.kind is TagKind)
    h.assert_true(items(3)?.id == id)
    _closed(h, dir)?
    let snapshot = OpenRepository.at_id(dir, id.hex) as Snapshot
    h.assert_true(snapshot.read_objects([id; old]) is MissingObject)
    let budget = _Budget(where count = 2)
    let store = _store(dir, budget)?
    let repeat_ids = store.read_objects([id; id]) as Array[GitObject] val
    h.assert_eq[USize](2, repeat_ids.size())
    h.assert_eq[USize](0, budget.objects)
    _closed(h, dir)?
    let short = _store(dir, _Budget(where count = 2))?
    h.assert_true(short.read_objects([id; marker]) is InvalidData)
    _closed(h, dir)?
    let missing = ObjectId.from_body(BlobKind, "absent")?
    let error_result = OpenRepository.read_objects(dir, [id; missing])
    h.assert_true(error_result is MissingObject)
    _closed(h, dir)?

  fun _closed(h: TestHelper, dir: FilePath) ? =>
    ifdef linux then
      let path = FilePath(FileAuth(h.env.root), "/proc/self/fd")
      if not path.exists() then return end
      let fds = Directory(path)?
      let entries: Array[String] val =
        try fds.entries()? else error then fds.dispose() end
      let prefix: String = dir.canonical()?.path + "/"
      for entry in entries.values() do
        // Descriptors can disappear between listing and lookup.
        try
          let target = path.join(entry)?.canonical()?.path
          h.assert_false(target.at(prefix) and _Suffix(target, ".pack"))
        end
      end
    end

  fun _read(
    dir: FilePath,
    id: ObjectId,
    budget: _Budget,
    limit: USize,
    index_limit: USize = _Index.limit())
    : Bool ?
  =>
    let store = _store(dir, budget)?
    match store.load(id, limit, index_limit)
    | InvalidData => false
    | let err: GitError => error
    else true
    end

  fun _store(dir: FilePath, budget: _Budget): _IndexedStore ? =>
    let reader = _Local(dir)
    let objects = dir.join("objects")?
    _IndexedStore(reader, objects, reader._list(objects)?, budget)
