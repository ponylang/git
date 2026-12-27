use "collections"
use "pony_test"

class \nodoc\ iso _TestWithRefs is UnitTest
  fun name(): String => "git/with-refs"

  fun apply(h: TestHelper) ? =>
    let repo = OpenRepository.from_objects([]) as Repository
    let a = ObjectId.from_body(BlobKind, "a")?
    let b = ObjectId.from_body(BlobKind, "b")?
    for left in Range[USize].till(0, 8) do
      let input = _map(left, a)
      let first = repo.with_refs(input) as Repository
      input.clear()
      for right in Range[USize].till(0, 8) do
        let second = first.with_refs(_map(right, b)) as Repository
        let third = second.with_refs(first.refs) as Repository
        _check(h, second, right, b)?
        _check(h, first, left, a)?
        _check(h, third, left, a)?
        h.assert_eq[USize](0, repo.refs.size())
      end
    end
    _validation(h, repo, a)?
    _graph(h, a)?
    _count(h, repo, a)?

  fun _map(mask: USize, id: ObjectId): Map[String, ObjectId] =>
    let names = Map[String, ObjectId]
    if (mask and 1) != 0 then names("HEAD") = id end
    if (mask and 2) != 0 then names("refs/heads/main") = id end
    if (mask and 4) != 0 then names("refs/tags/v") = id end
    names

  fun _check(h: TestHelper, repo: Repository, mask: USize, id: ObjectId) ? =>
    let expected = _map(mask, id)
    h.assert_eq[USize](expected.size(), repo.refs.size())
    for key in ["HEAD"; "refs/heads/main"; "refs/tags/v"].values() do
      if expected.contains(key) then
        h.assert_true(id == repo.refs(key)?)
        h.assert_true(repo.snapshot(key) is MissingObject)
      else
        h.assert_true(repo.snapshot(key) is MissingRef)
      end
    end

  fun _validation(h: TestHelper, repo: Repository, id: ObjectId) ? =>
    let names = Map[String, ObjectId]
    let part = "refs/x.lock".trim(0, 6)
    let high: String = "refs/tags/" + String.from_array([255])
    let suffix = recover val Array[U8].init('a', 1_019) end
    let long: String = "refs/" + String.from_array(suffix)
    for key in ["HEAD"; part; "refs/x/y"; "refs/tags/a=b"; high; long].values()
    do
      names(key) = id
    end
    let named = repo.with_refs(names) as Repository
    h.assert_eq[USize](6, named.refs.size())
    for key in named.refs.keys() do
      if key == part then h.assert_true(key.cpointer() isnt part.cpointer()) end
    end
    h.assert_true(id == named.refs("refs/x")?)
    for key in names.keys() do h.assert_true(id == named.refs(key)?) end
    let invalid: Array[String] =
      [ "head"; "HEAD/x"; id.hex; "refs/"; "refs/x.lock"; "refs/a..b"
        "refs/a\x00b"; "refs/tags/v^{}"; long + "a"; "" ]
    for key in invalid.values() do
      names(key) = id
      h.assert_true(repo.with_refs(names) is InvalidRequest)
      names.remove(key)?
    end
    for key in ["HEAD"; "refs/x"].values() do
      names(key) = ObjectId._from_hex(_Names.zero())?
      h.assert_true(repo.with_refs(names) is InvalidRequest)
      names(key) = id
    end

  fun _graph(h: TestHelper, absent: ObjectId) ? =>
    let who = Signature("A", "a@b", 1)?
    let blob = GitObject.from_body(BlobKind, "file")?
    let tree = WriteTree([Entry("f", blob.id, "100644")?]) as GitObject
    let tip = CommitTree(tree.id, [], who, "tip") as GitObject
    let note =
      WriteTag(tip.id, CommitKind, "refs/tags/v1", who, "") as GitObject
    let bad = GitObject.from_body(TagKind, "bad")?
    let extra = GitObject.from_body(BlobKind, "extra")?
    let repo =
      OpenRepository.from_objects([blob; tree; tip; note; bad; extra])
        as Repository
    let names = _map(7, tip.id)
    let alias = "refs/tags/alias"
    names(alias) = note.id
    names("refs/heads/indirect") = note.id
    names("refs/blob") = blob.id
    names("refs/tree") = tree.id
    names("refs/bad") = bad.id
    names("refs/missing") = absent
    let named = repo.with_refs(names) as Repository
    names.clear()
    h.assert_true(named.refs("refs/blob")? == blob.id)
    h.assert_true(named.refs("refs/tree")? == tree.id)
    h.assert_true(named.snapshot("refs/missing") is MissingObject)
    h.assert_true(named.peel_object(named.refs("refs/bad")?) is InvalidData)
    let view = named.snapshot(alias) as Snapshot
    h.assert_eq[String](alias, view.name)
    h.assert_true(view.tip == note.id)
    h.assert_true(view.commit == tip.id)
    h.assert_eq[String]("file", view.file("f") as String)
    let observed = view.tag_ref() as TagRef
    h.assert_true(observed.id == note.id)
    h.assert_eq[String](alias, observed.name)
    let edits: Array[Edit] = [Put("f", "new")]
    let branch = named.snapshot("refs/heads/main") as Snapshot
    let change = branch.edit(edits, who, "edit") as Update
    h.assert_eq[String]("refs/heads/main", change.name)
    h.assert_true((change.old_id as ObjectId) == tip.id)
    for key in ["HEAD"; alias; "refs/tags/v"; "refs/heads/indirect"].values() do
      let other = named.snapshot(key) as Snapshot
      h.assert_true(other.edit(edits, who, "edit") is InvalidRequest)
    end
    let empty = named.with_refs(names) as Repository
    h.assert_true(empty.snapshot(alias) is MissingRef)
    h.assert_true((empty.read_object(extra.id) as GitObject).body is extra.body)
    let pin = empty.at_id(tip.id.hex) as Snapshot
    h.assert_eq[String]("file", pin.file("f") as String)
    h.assert_true(pin.edit(edits, who, "edit") is InvalidRequest)

  fun _count(h: TestHelper, repo: Repository, id: ObjectId) ? =>
    let names = Map[String, ObjectId](100_002)
    for i in Range[USize].till(0, 100_000) do
      names("refs/tags/" + i.string()) = id
    end
    for head in [false; true].values() do
      if head then names("HEAD") = id end
      let named = repo.with_refs(names) as Repository
      h.assert_eq[USize](names.size(), named.refs.size())
      for key in names.keys() do
        if named.refs(key)? != id then h.fail("Wrong direct ID"); return end
      end
      names("refs/extra") = id
      h.assert_true(repo.with_refs(names) is InvalidRequest)
      names.remove("refs/extra")?
    end
