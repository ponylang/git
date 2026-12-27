use "collections"
use "pony_test"

class \nodoc\ iso _TestPeelObject is UnitTest
  fun name(): String => "git/peel-object"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let commit = _Fixture.commit(tree, [], "body")?
    let blob = _Object(3, "\xff\x00\n")?
    let bad = _annotation(blob, "tree")?
    let outer = _annotation(bad, "tag")?
    let short = _Object(4, "object " + _Hex(commit.id) + "\n")?
    let absent = _annotation(_Object(3, "missing")?, "blob")?
    let bottom = _annotation(blob, "blob")?
    let wrong = _annotation(bottom, "blob")?
    let objects: Array[_Object] val =
      recover val
        [short; commit; tree; blob; bad; outer; absent; bottom; wrong]
      end
    let view = _Fixture.snapshot(short, objects)?
    let valid = view.peel_object(ObjectId._create(bottom.id)) as GitObject
    h.assert_eq[String](blob.body, valid.body)
    // The commit reader follows just the object header.
    h.assert_eq[String](_Hex(commit.id), view.commit.hex)
    for item in [short; bad; outer; wrong].values() do
      h.assert_true(view.peel_object(ObjectId._create(item.id)) is InvalidData)
    end
    let broken = ObjectId._create(absent.id)
    h.assert_true(view.peel_object(broken) is MissingObject)
    let raw = view.peel_object(view.commit) as GitObject
    h.assert_true(raw.id == view.commit)
    h.assert_true(raw.kind is CommitKind)
    h.assert_eq[String](commit.body, raw.body)

    let chain = recover iso Array[_Object] end
    chain .> push(commit) .> push(blob) .> push(bottom)
    var top = bottom
    for i in Range[USize].till(1, 32) do
      top = _annotation(top, "tag")?
      chain.push(top)
    end
    let over = _annotation(top, "tag")?
    chain.push(over)
    let malformed = _Object(2, "bad")?
    let folder = _annotation(malformed, "tree")?
    chain .> push(malformed) .> push(folder)
    let header: String =
      "# v2 git bundle\n" + _Hex(over.id) + " refs/tags/outer\n\n"
    let repo = ReadBundle(header + _WritePack(consume chain)?) as Repository
    let too_many = repo.refs("refs/tags/outer")?
    h.assert_true(repo.peel_object(too_many) is InvalidData)
    let start = ObjectId._create(top.id)
    let peeled = repo.peel_object(start) as GitObject
    h.assert_eq[String](_Hex(blob.id), peeled.id.hex)
    h.assert_true(peeled.kind is BlobKind)
    h.assert_eq[String](blob.body, peeled.body)
    h.assert_true((repo.read_object(start) as GitObject).kind is TagKind)
    // The commit is present but its root tree is absent.
    let tip = repo.peel_object(view.commit) as GitObject
    h.assert_true(tip.id == view.commit)
    let result = repo.peel_object(ObjectId._create(folder.id)) as GitObject
    h.assert_true(result.kind is TreeKind)
    h.assert_eq[String](_Hex(malformed.id), result.id.hex)
    h.assert_eq[String](malformed.body, result.body)

  fun _annotation(target: _Object, kind: String): _Object ? =>
    let body: String =
      "object " + _Hex(target.id) + "\ntype " + kind + "\ntag v1\n\n"
    _Object(4, body)?
