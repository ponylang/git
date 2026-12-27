use "collections"
use "pony_test"

class \nodoc\ iso _TestPathHistory is UnitTest
  fun name(): String => "git/path-history"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "data")?
    let file = _Object(2, "100644 a\x00" + blob.id)?
    let script = _Object(2, "100755 a\x00" + blob.id)?
    let tree = _Object(2, "40000 a\x00" + file.id)?
    let root = _Fixture.commit(file, [], "root")?
    let edit = _Fixture.commit(script, [root], "mode")?
    let side = _Fixture.commit(tree, [root], "side")?
    let merge = _Fixture.commit(tree, [edit; side], "merge")?
    let tip = _Fixture.commit(tree, [merge], "same")?
    let marker = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let objects: Array[_Object] val =
      recover val [file; script; tree; root; edit; merge; tip; marker] end
    let view = _Fixture.snapshot(marker, objects)?
    let page = view.path_history("a", 1) as PathHistory
    h.assert_eq[USize](0, page.changes.size())
    let next = page.next_commit as ObjectId
    h.assert_eq[String](_Hex(merge.id), next.hex)
    let rest = view.path_history("a", 3, next) as PathHistory
    h.assert_true(rest.next_commit is None)
    h.assert_eq[USize](3, rest.changes.size())
    h.assert_true(next == rest.changes(0)?)
    h.assert_eq[String](_Hex(edit.id), rest.changes(1)?.hex)
    h.assert_eq[String](_Hex(root.id), rest.changes(2)?.hex)
    let nested = view.path_history("a/a", 1_000) as PathHistory
    h.assert_eq[USize](1, nested.changes.size())
    h.assert_true(next == nested.changes(0)?)
    h.assert_true(view.path_history("a", 1, view.tip) is Unsupported)
    h.assert_true(view.path_history("a", 0) is InvalidRequest)
    h.assert_true(view.path_history("a", 1_001) is InvalidRequest)
    for path in [""; "/a"; "a/"; "a/../b"].values() do
      h.assert_true(view.path_history(path, 1) is InvalidRequest)
    end

    let refname = "refs/tags/event"
    let names =
      recover val Map[String, ObjectId] .> update(refname, view.tip) end
    let named = Repository._create(names, view._store())
    let tagged = named.path_history(refname, "a/a", 1_000) as PathHistory
    h.assert_eq[USize](1, tagged.changes.size())
    h.assert_true(next == tagged.changes(0)?)
    h.assert_true(tagged.next_commit is None)
    let repo = ReadPack.repository(_WritePack(objects)?) as Repository
    h.assert_true(repo.path_history(refname, "a", 1) is MissingRef)
    h.assert_true(repo.path_history(view.tip, "a", 1) is Unsupported)
    h.assert_true(repo.path_history(refname, "a", 0) is InvalidRequest)
    h.assert_true(repo.path_history(refname, "a", 1_001) is InvalidRequest)
    h.assert_true(repo.path_history(refname, "../a", 1) is InvalidRequest)
    let start_page = repo.path_history(view.commit, "a", 1) as PathHistory
    h.assert_eq[USize](0, start_page.changes.size())
    let cursor = start_page.next_commit as ObjectId
    h.assert_true(next == cursor)
    let last_page = repo.path_history(cursor, "a", 3) as PathHistory
    h.assert_true(last_page.next_commit is None)
    h.assert_eq[USize](3, last_page.changes.size())
    for (i, expected) in rest.changes.pairs() do
      h.assert_true(expected == last_page.changes(i)?)
    end
    let sparse = ReadPack.repository(_WritePack([tree; tip; merge])?)
      as Repository
    let edge = sparse.path_history(view.commit, "a", 1) as PathHistory
    h.assert_eq[USize](0, edge.changes.size())
    h.assert_true((edge.next_commit as ObjectId) == next)
    h.assert_true(sparse.path_history(view.commit, "a/a", 1) is MissingObject)
    h.assert_true(sparse.path_history(view.commit, "a", 2) is MissingObject)

    let shallow = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    h.assert_true(shallow.path_history("a", 1) is MissingObject)
    let partial = _Fixture.snapshot(tip, recover val [tree; tip; merge] end)?
    let first = partial.path_history("a", 1) as PathHistory
    h.assert_eq[USize](0, first.changes.size())
    h.assert_true(partial.path_history("a/a", 1) is MissingObject)
    let store = view._store()
    let path = _Path.parts("a")?
    let size = tree.body.size() * 2
    let id = view.commit
    let few = _PathHistory(store, id, false, path, 1, size, 1)
    h.assert_true(few is InvalidData)
    let short = _PathHistory(store, id, false, path, 1, size - 1, 2)
    h.assert_true(short is InvalidData)
    let exact = _PathHistory(store, id, false, path, 1, size, 2) as PathHistory
    h.assert_true((exact.next_commit as ObjectId) == next)

    for mode in ["120000"; "160000"].values() do
      let link = _Object(2, mode + " a\x00" + blob.id)?
      let add = _Fixture.commit(link, [], "add")?
      let empty = _Object(2, "")?
      let drop = _Fixture.commit(empty, [add], "delete")?
      let links =
        _Fixture.snapshot(drop, recover val [link; add; empty; drop] end)?
      let result = links.path_history("a", 2) as PathHistory
      h.assert_eq[USize](2, result.changes.size())
      h.assert_true(result.changes(0)? == links.commit)
      h.assert_eq[String](_Hex(add.id), result.changes(1)?.hex)
    end

    let chain = recover iso Map[String, _Object] end
    chain(file.id) = file
    chain(root.id) = root
    var last = root
    for i in Range[USize].till(0, 1_000) do
      last = _Fixture.commit(file, [last], "same")?
      chain(last.id) = last
    end
    let start = ObjectId._create(last.id)
    let history = _Read.snapshot("", start, consume chain) as Snapshot
    let full = history.path_history("a", 1_000) as PathHistory
    h.assert_eq[USize](0, full.changes.size())
    let resume = full.next_commit as ObjectId
    h.assert_eq[String](_Hex(root.id), resume.hex)
    let end_page = history.path_history("a", 1_000, resume) as PathHistory
    h.assert_eq[USize](1, end_page.changes.size())
    h.assert_true(resume == end_page.changes(0)?)
    h.assert_true(end_page.next_commit is None)
