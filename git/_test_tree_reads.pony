use "pony_test"

class \nodoc\ iso _TestTreeReads is UnitTest
  fun name(): String => "git/literal-tree-reads"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "a\x00b")?
    let empty = _Object(2, "")?
    let child = _Object(2, "100755 run\x00" + blob.id)?
    let high = String.from_array([255])
    let body: String =
      "40000 a\x00" + child.id + "40000 b\x00" + child.id +
      "40000 empty\x00" + empty.id + "120000 link\x00" + blob.id +
      "160000 module\x00" + _Names.raw_zero() +
      "100644 " + high + "\x00" + blob.id
    let tree = _Object(2, body)?
    let root = ObjectId._create(tree.id)
    let repo = _open(recover val [blob; empty; child; tree] end)?
    let leaves = repo.tree_leaves(root) as Array[TreeLeaf] val
    let paths = ["a/run"; "b/run"; "link"; "module"; high]
    let modes = ["100755"; "100755"; "120000"; "160000"; "100644"]
    h.assert_eq[USize](paths.size(), leaves.size())
    for (i, path) in paths.pairs() do
      let item = repo.lookup_tree_entry(root, path) as Entry
      let leaf = leaves(i)?
      h.assert_eq[String](path, leaf.path)
      h.assert_eq[String](modes(i)?, item.mode)
      h.assert_eq[String](item.name, leaf.entry.name)
      h.assert_eq[String](item.mode, leaf.entry.mode)
      h.assert_true(item.id == leaf.entry.id)
      if path == "module" then
        h.assert_eq[String](_Names.zero(), item.id.hex)
      else
        h.assert_eq[String](_Hex(blob.id), item.id.hex)
      end
      if (path == "link") or (path == "module") then
        h.assert_true(repo.tree_file(root, path) is InvalidRequest)
      else
        h.assert_eq[String](blob.body, repo.tree_file(root, path) as String)
      end
      h.assert_true(repo.tree_entries(root, path) is InvalidRequest)
    end

    let entries = repo.tree_entries(root) as Array[Entry] val
    h.assert_eq[USize](6, entries.size())
    for dir in ["a"; "b"; "empty"].values() do
      let entry = repo.lookup_tree_entry(root, dir) as Entry
      let direct = repo.tree_entries(entry.id) as Array[Entry] val
      let nested = repo.tree_entries(root, dir) as Array[Entry] val
      h.assert_eq[USize](nested.size(), direct.size())
      h.assert_true(repo.tree_file(root, dir) is InvalidRequest)
      if dir == "empty" then
        h.assert_eq[USize](0, nested.size())
      else
        h.assert_eq[USize](1, nested.size())
        h.assert_eq[String]("run", direct(0)?.name)
        h.assert_true(nested(0)?.id == direct(0)?.id)
        let relative = repo.tree_leaves(entry.id) as Array[TreeLeaf] val
        h.assert_eq[String]("run", relative(0)?.path)
        h.assert_eq[String](
          blob.body, repo.tree_file(entry.id, "run") as String)
      end
    end
    _paths(h, repo, root)?
    _kinds(h, tree, blob)?
    _partial(h, tree, child, empty, blob)?

  fun _open(items: Array[_Object] val): Repository ? =>
    ReadPack.repository(_WritePack(items)?) as Repository

  fun _paths(h: TestHelper, repo: Repository, root: ObjectId) ? =>
    let long: String = "x" * 4096
    let deep: String = ("x/" * 63) + "x"
    for path in [long; deep; "a/missing"].values() do
      h.assert_true(repo.lookup_tree_entry(root, path) is MissingPath)
      h.assert_true(repo.tree_file(root, path) is MissingPath)
      h.assert_true(repo.tree_entries(root, path) is MissingPath)
    end
    for path in ["a//b"; ".GiT"; "link/x"; long + "x"; deep + "/x"].values() do
      h.assert_true(repo.lookup_tree_entry(root, path) is InvalidRequest)
      h.assert_true(repo.tree_file(root, path) is InvalidRequest)
      h.assert_true(repo.tree_entries(root, path) is InvalidRequest)
    end
    h.assert_true(repo.tree_file(root, "") is InvalidRequest)
    h.assert_true(repo.lookup_tree_entry(root, "") is InvalidRequest)
    let huge = _Object(2, "100644 " + long + "x\x00" + _Names.raw_zero())?
    let store = _open(recover val [huge] end)?
    h.assert_true(store.tree_leaves(ObjectId._create(huge.id)) is InvalidData)

  fun _kinds(h: TestHelper, tree: _Object, blob: _Object) ? =>
    let commit = _Fixture.commit(tree, [], "head")?
    let annotation = _Object(4, "object " + _Hex(tree.id) + "\ntype tree\n")?
    let bad = _Object(2, "bad")?
    let repo = _open(recover val [blob; commit; annotation; bad] end)?
    for obj in [blob; commit; annotation].values() do
      let id = ObjectId._create(obj.id)
      h.assert_true(repo.tree_leaves(id) is Unsupported)
      h.assert_true(repo.tree_entries(id, "..") is Unsupported)
      h.assert_true(repo.lookup_tree_entry(id, "") is Unsupported)
      h.assert_true(repo.tree_file(id, "") is Unsupported)
    end
    let absent = ObjectId._create(tree.id)
    h.assert_true(repo.tree_leaves(absent) is MissingObject)
    h.assert_true(repo.tree_entries(absent, "..") is MissingObject)
    h.assert_true(repo.lookup_tree_entry(absent, "") is MissingObject)
    h.assert_true(repo.tree_file(absent, "") is MissingObject)
    let invalid = ObjectId._create(bad.id)
    h.assert_true(repo.tree_leaves(invalid) is InvalidData)
    h.assert_true(repo.tree_entries(invalid) is InvalidData)
    h.assert_true(repo.lookup_tree_entry(invalid, "x") is InvalidData)
    h.assert_true(repo.tree_file(invalid, "x") is InvalidData)
    h.assert_true(repo.tree_entries(invalid, "..") is InvalidRequest)
    h.assert_true(repo.lookup_tree_entry(invalid, "") is InvalidRequest)
    h.assert_true(repo.tree_file(invalid, "") is InvalidRequest)

  fun _partial(
    h: TestHelper,
    tree: _Object,
    child: _Object,
    empty: _Object,
    blob: _Object)
    ?
  =>
    let repo = _open(recover val [tree; child; empty] end)?
    let root = ObjectId._create(tree.id)
    h.assert_true(repo.tree_file(root, "a/run") is MissingObject)
    let executable = repo.lookup_tree_entry(root, "a/run") as Entry
    h.assert_eq[String](_Hex(blob.id), executable.id.hex)
    let leaves = repo.tree_leaves(root) as Array[TreeLeaf] val
    h.assert_eq[USize](5, leaves.size())
    let bad = _Object(2, "bad")?
    for obj in [child; bad; blob].values() do
      let data: String =
        "100644 a\x00" + blob.id + "40000 b\x00" + obj.id +
        "100644 c\x00" + empty.id
      let folder = _Object(2, data)?
      let id = ObjectId._create(folder.id)
      let store = _open(recover val [folder; bad; blob; empty] end)?
      let entry = store.lookup_tree_entry(id, "b") as Entry
      h.assert_eq[String](_Hex(obj.id), entry.id.hex)
      h.assert_eq[String](blob.body, store.tree_file(id, "a") as String)
      h.assert_true(store.tree_file(id, "c") is InvalidData)
      h.assert_eq[USize](3, (store.tree_entries(id) as Array[Entry] val).size())
      let err: GitError =
        if obj is child then MissingObject else InvalidData end
      h.assert_true(store.tree_leaves(id) is err)
      h.assert_true(store.tree_entries(id, "b") is err)
      h.assert_true(store.lookup_tree_entry(id, "b/x") is err)
      h.assert_true(store.tree_file(id, "b/x") is err)
    end
