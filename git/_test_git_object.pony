use "pony_test"

class \nodoc\ iso _TestGitObject is UnitTest
  fun name(): String => "git/read-object"

  fun apply(h: TestHelper) ? =>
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

  fun _check(h: TestHelper, view: Snapshot, obj: _Object, kind: ObjectKind) ? =>
    let id = ObjectId._create(obj.id)
    let found = view.read_object(id) as GitObject
    h.assert_true(found.id == id)
    h.assert_true(found.kind is kind)
    h.assert_eq[String](obj.body, found.body)
