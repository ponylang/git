use "pony_test"

class \nodoc\ iso _TestGitObject is UnitTest
  fun name(): String => "git/read-object"

  fun apply(h: TestHelper) ? =>
    h.assert_eq[String](
      "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
      ObjectId.from_body(BlobKind, "")?.hex)
    h.assert_eq[String](
      "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
      ObjectId.from_body(TreeKind, "")?.hex)
    let blob = _Object(3, "a\x00b\n")?
    let tree = _Object(2, "100644 a\x00" + blob.id)?
    let commit = _Fixture.commit(tree, [], "message\n")?
    let annotation =
      _Object(4, "object " + _Hex(commit.id) + "\ntype commit\n")?
    let extra = _Object(3, "")?
    let objects: Array[_Object] val =
      recover val [annotation; commit; tree; blob; extra] end
    let view = _Fixture.snapshot(commit, objects)?
    _check(h, view, commit, CommitKind)?
    _check(h, view, tree, TreeKind)?
    _check(h, view, blob, BlobKind)?
    _check(h, view, extra, BlobKind)?
    // Reading the tag by ID requires no tag name or blank line.
    _check(h, view, annotation, TagKind)?
    h.assert_true(view.tag_info(ObjectId._create(annotation.id)) is InvalidData)
    let absent = _Object(3, "missing")?
    let missing = ObjectId._create(absent.id)
    h.assert_true(view.read_object(missing) is MissingObject)

    let ref_name = "refs/tags/asset"
    let header: String =
      "# v2 git bundle\n" + _Hex(blob.id) + " " + ref_name + "\n\n"
    let pack = _WritePack(recover val [blob; extra] end)?
    let repo = ReadBundle(header + pack) as Repository
    let all = repo.object_ids()
    h.assert_eq[USize](2, all.size())
    h.assert_true(all.contains(ObjectId._create(extra.id), {(a, b) => a == b }))
    h.assert_true(all.contains(ObjectId._create(blob.id), {(a, b) => a == b }))
    h.assert_true(repo.snapshot(ref_name) is Unsupported)
    let pin = repo.refs(ref_name)?
    let item = repo.read_object(pin) as GitObject
    h.assert_true(item.kind is BlobKind)
    h.assert_true(item.id == pin)
    h.assert_eq[String](blob.body, item.body)
    let other = ObjectId._create(extra.id)
    let empty = repo.read_object(other) as GitObject
    h.assert_true(empty.id == other)
    h.assert_true(empty.kind is BlobKind)
    h.assert_eq[String]("", empty.body)
    h.assert_true(repo.read_object(missing) is MissingObject)
    let query = [other; pin; pin; other]
    let bytes = blob.body.size() * 2
    let store: _Objects = recover val _Pack.read(pack)? end
    let exact = _Read.read_objects(store, query, bytes) as Array[GitObject] val
    let short = _Read.read_objects(store, query, bytes - 1)
    h.assert_true(short is InvalidData)
    let absent_first = _Read.read_objects(store, [missing; pin], 0)
    h.assert_true(absent_first is MissingObject)
    let large_first = _Read.read_objects(store, [pin; missing], 0)
    h.assert_true(large_first is InvalidData)
    let zero = _Read.read_objects(store, [other], 0) as Array[GitObject] val
    h.assert_eq[USize](1, zero.size())
    h.assert_true(zero(0)?.id == other)
    let again = repo.read_objects(query) as Array[GitObject] val
    for answer in [exact; again].values() do
      h.assert_eq[USize](4, answer.size())
      h.assert_eq[String]("", answer(0)?.body)
      h.assert_eq[String](blob.body, answer(1)?.body)
      h.assert_eq[String](blob.body, answer(2)?.body)
      h.assert_eq[String]("", answer(3)?.body)
    end
    let ids = [ObjectId._create(annotation.id); view.commit; pin; other; pin]
    let found = view.read_objects(ids) as Array[GitObject] val
    h.assert_eq[USize](5, found.size())
    for (i, id) in ids.pairs() do
      let expected = view.read_object(id) as GitObject
      h.assert_true(expected.kind is found(i)?.kind)
      h.assert_true(id == found(i)?.id)
      h.assert_eq[String](expected.body, found(i)?.body)
    end
    h.assert_true(repo.read_objects([pin; missing]) is MissingObject)
    h.assert_true(view.read_objects([pin; missing]) is MissingObject)
    let none = repo.read_objects([]) as Array[GitObject] val
    h.assert_eq[USize](0, none.size())
    let many = Array[ObjectId].init(pin, 1_000)
    let full = view.read_objects(many) as Array[GitObject] val
    h.assert_eq[USize](1_000, full.size())
    many.unshift(missing)
    h.assert_true(view.read_objects(many) is InvalidRequest)
    h.assert_true(repo.read_objects(many) is InvalidRequest)
    let large = GitObject.from_body(BlobKind, "x".mul(262_144))?
    let source = OpenRepository.from_objects([large]) as Repository
    let chunk = Array[ObjectId].init(large.id, 512)
    let limit = source.read_objects(chunk) as Array[GitObject] val
    h.assert_eq[USize](512, limit.size())
    chunk.push(large.id)
    h.assert_true(source.read_objects(chunk) is InvalidData)

  fun _check(h: TestHelper, view: Snapshot, obj: _Object, kind: ObjectKind) ? =>
    let id = ObjectId._create(obj.id)
    let found = view.read_object(id) as GitObject
    h.assert_true(found.id == id)
    h.assert_true(found.kind is kind)
    h.assert_true(ObjectId.from_body(found.kind, found.body)? == id)
    h.assert_eq[String](obj.body, found.body)

class \nodoc\ iso _TestParseObject is UnitTest
  fun name(): String => "git/parse-object"

  fun apply(h: TestHelper) ? =>
    let absent = _Object(3, "not in the bundle")?
    let zero = _Hex.decode(_Names.zero())?
    let entries: String =
      "100644 file\x00" + absent.id + "100644 zero\x00" + zero
    let directory = _Object(2, entries)?
    let root = _Object(2, "")?
    let tip = _Fixture.commit(root, [], "message\n")?
    let text: String =
      "object " + _Hex(absent.id) + "\ntype blob\ntag asset\n\nnote"
    let annotation = _Object(4, text)?
    let blob = _Object(3, "\xff\x00\n")?
    let bad_tag = _Object(4, tip.body)?
    let bad_commit = _Object(1, annotation.body)?
    let bad_tree = _Object(2, "100644 .Git\x00" + absent.id)?
    let items: Array[_Object] val =
      recover val
        [directory; tip; annotation; blob; bad_tag; bad_commit; bad_tree]
      end
    let pack = _WritePack(items)?
    let header: String =
      "# v2 git bundle\n" + _Hex(tip.id) + " refs/heads/main\n\n"
    let repo = ReadBundle(header + pack) as Repository
    h.assert_true(repo.read_object(ObjectId._create(root.id)) is MissingObject)
    let missing = ObjectId._create(absent.id)
    h.assert_true(repo.read_object(missing) is MissingObject)

    let info = _read(repo, tip)?.parse() as CommitInfo
    h.assert_eq[String](_Hex(tip.id), info.id.hex)
    h.assert_eq[String](_Hex(root.id), info.tree.hex)
    h.assert_eq[String]("message\n", info.message)
    let parsed_tag = _read(repo, annotation)?.parse() as TagInfo
    h.assert_eq[String](_Hex(annotation.id), parsed_tag.id.hex)
    h.assert_eq[String](_Hex(absent.id), parsed_tag.target.hex)
    h.assert_true(parsed_tag.target_kind is BlobKind)
    let tree = _read(repo, directory)?.parse() as Array[Entry] val
    h.assert_eq[USize](2, tree.size())
    h.assert_eq[String]("file", tree(0)?.name)
    h.assert_eq[String](_Hex(absent.id), tree(0)?.id.hex)
    h.assert_eq[String]("zero", tree(1)?.name)
    h.assert_eq[String](_Names.zero(), tree(1)?.id.hex)
    h.assert_eq[String](blob.body, _read(repo, blob)?.parse() as String)
    let inventory = repo.object_ids()
    for bad in [bad_tag; bad_commit; bad_tree].values() do
      let item = _read(repo, bad)?
      h.assert_true(inventory.contains(item.id, {(a, b) => a == b }))
      h.assert_true(item.parse() is InvalidData)
      h.assert_eq[String](bad.body, item.body)
    end

  fun _read(repo: Repository, obj: _Object): GitObject ? =>
    repo.read_object(ObjectId._create(obj.id)) as GitObject

class \nodoc\ iso _TestLooseObject is UnitTest
  fun name(): String => "git/loose-object"

  fun apply(h: TestHelper) ? =>
    let data = String.from_array([0; 255; 1])
    for kind in
      [as ObjectKind: BlobKind; CommitKind; TreeKind; TagKind].values()
    do
      let item = GitObject.from_body(kind, data)?
      let encoded = item.loose_bytes() as String
      let found = GitObject.from_loose(encoded)?
      h.assert_true(found.id == ObjectId.from_body(kind, data)?)
      h.assert_true(found.id == item.id)
      h.assert_true(found.kind is kind)
      h.assert_eq[String](data, found.body)
      if kind is BlobKind then
        h.assert_eq[String](data, found.parse() as String)
      else
        h.assert_true(found.parse() is InvalidData)
      end
    end
    let raw = "blob 0\x00"
    let valid = _Zlib.store(raw)
    let empty = GitObject.from_loose(valid)?
    h.assert_true(empty.kind is BlobKind)
    h.assert_eq[String]("", empty.body)
    let n = (empty.loose_bytes() as String).size()
    let size = raw.size()
    let exact = empty._loose_bytes(size, n) as String
    let decoded = GitObject.from_loose(exact)?
    h.assert_true(decoded.id == empty.id)
    h.assert_true(decoded.kind is BlobKind)
    h.assert_eq[String]("", decoded.body)
    h.assert_true(empty._loose_bytes(size - 1, 100) is InvalidData)
    h.assert_true(empty._loose_bytes(size, n - 1) is InvalidData)
    let one = GitObject.from_body(BlobKind, "x")?
    h.assert_true(one._loose_bytes(size, 100) is InvalidData)
    let truncated = valid.trim(0, valid.size() - 1)
    for bad in
      [ ""; valid + valid; truncated; truncated + "!"
        _Zlib.store("blob 00\x00"); _Zlib.store("blob 1\x00")
        _Zlib.store("blob 0"); _Zlib.store("file 0\x00")].values()
    do
      try
        GitObject.from_loose(bad)?
        h.fail("Accepted a malformed loose object")
      end
    end
    // Insert empty nonfinal stored blocks after the zlib header.
    // The original block still carries the body and ends the stream.
    let block = String.from_array([0; 0; 0; 255; 255])
    let prefix: String =
      recover val
        let out = String(1_000_002)
        out.append(valid, 0, 2)
        var i: USize = 0
        while i < 199_999 do
          out.append(block)
          i = i + 1
        end
        out
      end
    let final_block = valid.trim(2)
    let at_limit = GitObject.from_loose(prefix + final_block)?
    h.assert_true(empty.id == at_limit.id)
    try
      GitObject.from_loose(prefix + block + final_block)?
      h.fail("Accepted 200,001 DEFLATE blocks")
    end
