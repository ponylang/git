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

  fun _check(h: TestHelper, view: Snapshot, obj: _Object, kind: ObjectKind) ? =>
    let id = ObjectId._create(obj.id)
    let found = view.read_object(id) as GitObject
    h.assert_true(found.id == id)
    h.assert_true(found.kind is kind)
    h.assert_true(ObjectId.from_body(found.kind, found.body)? == id)
    h.assert_eq[String](obj.body, found.body)
