use "collections"
use "pony_test"

class \nodoc\ iso _TestWriteTree is UnitTest
  fun name(): String => "git/write-tree"

  fun apply(h: TestHelper) ? =>
    let empty = WriteTree([]) as GitObject
    h.assert_true(empty.kind is TreeKind)
    h.assert_eq[String]("", empty.body)
    h.assert_eq[String]("4b825dc642cb6eb9a060e54bf8d69288fbee4904", empty.id.hex)
    let child = Entry("src", empty.id, "40000")?
    let parent = WriteTree([child]) as GitObject
    h.assert_eq[String]("40000 src\x00" + empty.id._raw()?, parent.body)
    let fid = ObjectId.from_hex(("0" * 39) + "1")?
    let high = String.from_array([255])
    let special: String = " \t\n" + high
    let modes = ["100644"; "100755"; "40000"; "120000"; "160000"]
    for mode in modes.values() do
      for valid in [special; ".gitignore"; "x" * 4097].values() do
        let entry = Entry(valid, fid, mode)?
        h.assert_eq[String](valid, entry.name)
        h.assert_eq[String](mode, entry.mode)
        h.assert_true(fid == entry.id)
      end
      let a = Entry("a", fid, mode)?
      h.assert_true(WriteTree([a; a]) is InvalidRequest)
      let dot = Entry("a.", fid, "100644")?
      for other in modes.values() do
        let same = Entry("a", empty.id, other)?
        h.assert_true(WriteTree([a; dot; same]) is InvalidRequest)
      end
      let pair = WriteTree([dot; a]) as GitObject
      let first = (pair.parse() as Array[Entry] val)(0)?
      h.assert_eq[String](if mode == "40000" then "a." else "a" end, first.name)
    end
    for bad in [""; "."; ".."; ".GiT"; "/"; "a/b"; "a\x00b"].values() do
      h.assert_error({()? => Entry(bad, fid, "100644")? })
    end
    for bad in [""; "040000"; "100664"; "10064"; "100644 "].values() do
      h.assert_error({()? => Entry("a", fid, bad)? })
      let raw: String = bad + " a\x00" + fid._raw()?
      let parsed = GitObject.from_body(TreeKind, raw)?.parse()
      if bad == "100644 " then
        // The second space starts the name in the serialized tree.
        let items = parsed as Array[Entry] val
        h.assert_eq[String](" a", items(0)?.name)
      else
        h.assert_true(parsed is InvalidData)
      end
    end
    _order(h, fid, empty.id, high)?
    _paths(h, fid, empty.id, special)?
    _zero(h)?
    _limits(h, fid)?

  fun _order(h: TestHelper, id: ObjectId, other: ObjectId, high: String) ? =>
    let a = id._raw()?
    let b = other._raw()?
    let body: String =
      "100644 A\x00" + a + "100755 a.\x00" + b + "40000 a\x00" + a +
      "100644 a0\x00" + b + "160000 b\x00" + a + "120000 b.\x00" + b +
      "100644 " + high + "\x00" + a
    let entries =
      [ Entry(high, id, "100644")?; Entry("b.", other, "120000")?
        Entry("b", id, "160000")?; Entry("A", id, "100644")?
        Entry("a", id, "40000")?; Entry("a0", other, "100644")?
        Entry("a.", other, "100755")?]
    let expected = ObjectId.from_body(TreeKind, body)?
    for i in Range[USize].till(0, entries.size()) do
      let before: Array[Entry] val = entries.clone()
      let result = WriteTree(entries) as GitObject
      h.assert_true(result.id == expected)
      h.assert_eq[String](body, result.body)
      for (j, e) in before.pairs() do h.assert_true(e is entries(j)?) end
      let parsed = result.parse() as Array[Entry] val
      h.assert_eq[String](body, (WriteTree(parsed) as GitObject).body)
      entries.push(entries.shift()?)
    end

  fun _zero(h: TestHelper) ? =>
    let file = _Object(3, "v1")?
    let zero: String = "100644 z\x00" + _Names.raw_zero()
    let tree = _Object(2, "100644 a\x00" + file.id + zero)?
    let base = _Fixture.commit(tree, [], "base")?
    let view = _Fixture.snapshot(base, recover val [base; tree; file] end)?
    let entries = view.entries() as Array[Entry] val
    let sentinel = entries(1)?.id
    h.assert_eq[String](_Names.zero(), sentinel.hex)
    h.assert_error({()? => Entry("a", sentinel, "100644")? })
    h.assert_true(WriteTree(entries) is InvalidRequest)
    h.assert_error({()? => TreeLeaf("a", sentinel, "100644")? })
    let leaves = view.leaves() as Array[TreeLeaf] val
    h.assert_true(WriteTree.from_paths(leaves) is InvalidRequest)
    let kept: Array[TreeLeaf] = leaves.clone()
    kept.pop()?
    let built = WriteTree.from_paths(kept) as StagedTree
    h.assert_eq[String]("100644 a\x00" + file.id, built.root.body)
    let tree_id = ObjectId._create(tree.id)
    h.assert_true(view.blob(Entry("x", tree_id, "100644")?) is InvalidData)
    h.assert_true(view.blob(Entry("x", tree_id, "40000")?) is InvalidRequest)
    let bot = Signature("A", "a@b", 1)?
    let edit = view.edit([Put("a", "v2")], bot, "next") as Update
    let expected: String = "100644 a\x00" + _Object(3, "v2")?.id + zero
    let sent = _Sent(h, view, edit)?
    h.assert_eq[String](expected, sent(_Object(2, expected)?.id)?.body)

  fun _limits(h: TestHelper, id: ObjectId) ? =>
    let small = [Entry("src", id, "40000")?; Entry("a", id, "100644")?]
    let bytes: USize = (5 + 3 + 22) + (6 + 1 + 22)
    let exact = WriteTree._write(small, bytes) as GitObject
    h.assert_eq[USize](bytes, exact.body.size())
    h.assert_true(WriteTree._write(small, bytes - 1) is InvalidRequest)
    let items = Map[String, Entry]
    for entry in small.values() do items(entry.name) = entry end
    h.assert_eq[String](exact.body, _Tree.encode(items, bytes)?)
    h.assert_error({()? => _Tree.encode(items, bytes - 1)? })
    let entries = Array[Entry](100_001)
    var size: USize = 0
    for i in Range[USize].till(0, 100_000) do
      let filename = i.string()
      entries.push(Entry(filename, id, "100644")?)
      size = size + 28 + filename.size()
    end
    h.assert_eq[USize](size, (WriteTree(entries) as GitObject).body.size())
    entries.push(Entry("extra", id, "100644")?)
    h.assert_true(WriteTree(entries) is InvalidRequest)

  fun _paths(h: TestHelper, id: ObjectId, other: ObjectId, raw: String) ? =>
    for mode in ["100644"; "100755"; "120000"; "160000"].values() do
      let leaf = TreeLeaf("dir/" + raw, id, mode)?
      h.assert_eq[String]("dir/" + raw, leaf.path)
      h.assert_eq[String](raw, leaf.entry.name)
      h.assert_eq[String](mode, leaf.entry.mode)
      h.assert_true(id == leaf.entry.id)
    end
    for mode in ["40000"; "040000"; "100664"; ""].values() do
      h.assert_error({()? => TreeLeaf("a", id, mode)? })
    end
    let deep: String = ("a/" * 63) + "z"
    let long: String = "x" * 4096
    for path in [deep; long; ".gitignore"].values() do
      h.assert_eq[String](path, TreeLeaf(path, id, "100644")?.path)
    end
    let invalid =
      [ ""; "a//b"; "a/"; "/a"; "a/./b"; "a/../b"; "a/.GiT/b"
        "a\x00b/c"; "a/" + deep; long + "x" ]
    for path in invalid.values() do
      h.assert_error({()? => TreeLeaf(path, id, "100644")? })
    end
    let a = TreeLeaf("p/a", id, "160000")?
    let dot = TreeLeaf("p/a.", id, "100644")?
    let nested = TreeLeaf("p/a/b", id, "100644")?
    let first = TreeLeaf("0/x", id, "100644")?
    let same = TreeLeaf(a.path, other, "100755")?
    for last in [a; same; nested].values() do
      let rows = [first; a; dot; last]
      h.assert_true(WriteTree.from_paths(rows) is InvalidRequest)
      h.assert_true(rows(3)? is last)
      h.assert_true(WriteTree.from_paths(rows.reverse()) is InvalidRequest)
    end
    h.assert_true(WriteTree.from_paths([dot; nested]) isnt InvalidRequest)
    _path_limits(h, id)?
    _permutations(h, id, other, raw)?

  fun _path_limits(h: TestHelper, id: ObjectId) ? =>
    let empty = WriteTree.from_paths([]) as StagedTree
    h.assert_eq[USize](1, empty.objects.size())
    h.assert_true(empty.objects(0)? is empty.root)
    h.assert_eq[String](
      "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
      empty.root.id.hex)
    h.assert_true(WriteTree._from_paths([], 0, 0, 0) is InvalidRequest)
    h.assert_true(WriteTree._from_paths([], 0, 0, 1) isnt InvalidRequest)
    let pair = [TreeLeaf("a/x", id, "100644")?; TreeLeaf("b/x", id, "100644")?]
    let exact = WriteTree._from_paths(pair, 2, 6, 3) as StagedTree
    h.assert_eq[USize](2, exact.objects.size())
    h.assert_true(WriteTree._from_paths(pair, 1, 6, 3) is InvalidRequest)
    h.assert_true(WriteTree._from_paths(pair, 2, 5, 3) is InvalidRequest)
    h.assert_true(WriteTree._from_paths(pair, 2, 6, 2) is InvalidRequest)

  fun _permutations(
    h: TestHelper,
    id: ObjectId,
    other: ObjectId,
    raw: String)
    ?
  =>
    let y = Entry("y", id, "100755")?
    let z = Entry("z", other, "120000")?
    let child = WriteTree([y; z]) as GitObject
    let parent = WriteTree([Entry("x", child.id, "40000")?]) as GitObject
    for alt in [other; id].values() do
      let sibling = WriteTree([y; Entry("z", alt, "120000")?]) as GitObject
      let branch = WriteTree([Entry("x", sibling.id, "40000")?]) as GitObject
      let entries =
        [ Entry("a.", id, "100644")?
          Entry("a", parent.id, "40000")?
          Entry("a0", id, "160000")?
          Entry("b", branch.id, "40000")?
          Entry(raw, id, "100644")? ]
      let root = WriteTree(entries) as GitObject
      let expected = [root; parent; child]
      if alt != other then expected .> push(branch) .> push(sibling) end
      let all =
        [ TreeLeaf(raw, id, "100644")?
          TreeLeaf("a.", id, "100644")?
          TreeLeaf("a/x/y", id, "100755")?
          TreeLeaf("a/x/z", other, "120000")?
          TreeLeaf("a0", id, "160000")?
          TreeLeaf("b/x/y", id, "100755")?
          TreeLeaf("b/x/z", alt, "120000")? ]
      for offset in Range[USize].till(0, all.size()) do
        let rows = Array[TreeLeaf]
        for i in Range[USize].till(0, all.size()) do
          rows.push(all(((i * 3) + offset) % all.size())?)
        end
        for source in [rows; rows.reverse()].values() do
          let saved: Array[TreeLeaf] = source.clone()
          let built = WriteTree.from_paths(source) as StagedTree
          h.assert_eq[USize](saved.size(), source.size())
          for (i, item) in saved.pairs() do
            h.assert_true(item is source(i)?)
          end
          h.assert_true(root.id == built.root.id)
          h.assert_eq[USize](expected.size(), built.objects.size())
          let repo = OpenRepository.from_objects(built.objects) as Repository
          for obj in expected.values() do
            let found = repo.read_object(obj.id) as GitObject
            h.assert_true(found.kind is TreeKind)
            h.assert_eq[String](obj.body, found.body)
          end
          let diff = repo.diff_trees(None, root.id) as Array[TreeChange] val
          h.assert_eq[USize](all.size(), diff.size())
          for (i, change) in diff.pairs() do
            let leaf = all(i)?
            let entry = change.after as Entry
            h.assert_eq[String](leaf.path, change.path)
            h.assert_eq[String](leaf.entry.mode, entry.mode)
            h.assert_true(leaf.entry.id == entry.id)
          end
        end
      end
    end
