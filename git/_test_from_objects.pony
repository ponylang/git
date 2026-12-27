use "collections"
use "pony_test"

class \nodoc\ iso _TestFromObjects is UnitTest
  fun name(): String => "git/from-objects"

  fun apply(h: TestHelper) ? =>
    let empty = OpenRepository.from_objects([]) as Repository
    h.assert_eq[USize](0, empty.refs.size())
    h.assert_eq[USize](0, empty.object_ids().size())
    h.assert_true(empty.snapshot("HEAD") is MissingRef)
    let absent = ObjectId.from_hex("1" * 40)?
    h.assert_true(empty.read_object(absent) is MissingObject)
    _inventory(h, "")?
    for i in Range[USize].till(0, 256) do
      _inventory(h, String.from_array([0; i.u8(); 255]))?
    end
    _limits(h)?
    _graph(h)?

  fun _inventory(h: TestHelper, body: String) ? =>
    let items = Array[GitObject]
    for kind in
      [as ObjectKind: TagKind; BlobKind; CommitKind; TreeKind].values()
    do
      items.push(GitObject.from_body(kind, body)?)
    end
    for pass in Range[USize].till(0, 2) do
      if pass == 1 then items.reverse_in_place() end
      let repo = OpenRepository.from_objects(items) as Repository
      let ids = repo.object_ids()
      h.assert_eq[USize](4, ids.size())
      var previous: String = ""
      for id in ids.values() do
        h.assert_true(previous < id.hex)
        previous = id.hex
      end
      for obj in items.values() do
        let read = repo.read_object(obj.id) as GitObject
        h.assert_true(ids.contains(obj.id, {(x, y) => x == y }))
        h.assert_true(obj.id == read.id)
        h.assert_true(read.body is obj.body)
        h.assert_true(obj.kind is read.kind)
        h.assert_eq[String](body, read.body)
        if (body.size() > 0) and (obj.kind isnt BlobKind) then
          h.assert_true(read.parse() is InvalidData)
        end
      end
    end

  fun _limits(h: TestHelper) ? =>
    let a = GitObject.from_body(BlobKind, "")?
    let b = GitObject.from_body(BlobKind, "x12y".trim(1, 3))?
    let c = GitObject.from_body(BlobKind, "abc")?
    let same = GitObject.from_loose(b.loose_bytes() as String)?
    h.assert_true(OpenRepository.from_objects([a; a]) is InvalidRequest)
    h.assert_true(OpenRepository.from_objects([b; c; same]) is InvalidRequest)
    let items: Array[GitObject] val = [a; b; c]
    let exact = OpenRepository._from_objects(items, 3, 5) as Repository
    h.assert_eq[USize](3, exact.object_ids().size())
    h.assert_true(OpenRepository._from_objects(items, 2, 5) is InvalidRequest)
    h.assert_true(OpenRepository._from_objects(items, 3, 4) is InvalidData)
    let one = OpenRepository._from_objects([a], 1, 0) as Repository
    h.assert_eq[USize](1, one.object_ids().size())

  fun _graph(h: TestHelper) ? =>
    let who = Signature("A", "a@b", 1)?
    let file = GitObject.from_body(BlobKind, "a\x00b")?
    let entry = Entry("f", file.id, "100644")?
    let dir = WriteTree([entry]) as GitObject
    let child = Entry("d", dir.id, "40000")?
    let root = WriteTree([child]) as GitObject
    let base = CommitTree(root.id, [], who, "base") as GitObject
    let next = WriteTree([child; entry]) as GitObject
    let tip = CommitTree(next.id, [base.id], who, "tip") as GitObject
    let note =
      WriteTag(tip.id, CommitKind, "refs/tags/v1", who, "") as GitObject
    let extra = GitObject.from_body(TagKind, "unrelated")?
    let items = [note; tip; next; base; root; dir; file; extra]
    let repo = OpenRepository.from_objects(items) as Repository
    items.clear()
    let absent = GitObject.from_body(BlobKind, "replacement")?
    items.push(absent)
    h.assert_true(repo.read_object(absent.id) is MissingObject)
    h.assert_eq[USize](0, repo.refs.size())
    h.assert_true(repo.snapshot("refs/tags/v1") is MissingRef)
    let view = repo.at_id(note.id.hex) as Snapshot
    h.assert_eq[String]("", view.name)
    h.assert_true(view.tip == note.id)
    h.assert_true(view.commit == tip.id)
    h.assert_eq[String](file.body, view.file("d/f") as String)
    let other = view.read_object(extra.id) as GitObject
    h.assert_true(other.parse() is InvalidData)
    let first = repo.at_id(base.id.hex) as Snapshot
    let diff = DiffTrees(first, view) as Array[TreeChange] val
    h.assert_eq[USize](1, diff.size())
    h.assert_eq[String]("f", diff(0)?.path)
    for missing in [[note; next]; [note; tip]].values() do
      let part = OpenRepository.from_objects(missing) as Repository
      h.assert_true(part.at_id(note.id.hex) is MissingObject)
    end
    let selected: Array[GitObject] val =
      [repo.read_object(tip.id) as GitObject; next]
    let subset = OpenRepository.from_objects(selected) as Repository
    let partial_view = subset.at_id(tip.id.hex) as Snapshot
    h.assert_true(partial_view.file("f") is MissingObject)
    h.assert_true(partial_view.read_object(extra.id) is MissingObject)
