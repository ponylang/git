use "collections"
use "pony_test"

class \nodoc\ iso _TestWriteIndex is UnitTest
  fun name(): String => "git/build-index"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "data")?
    let empty = _Object(2, "")?
    let root = _DiffFixture(empty, [])?
    let blank = root.index_bytes() as String
    h.assert_eq[USize](32, blank.size())
    h.assert_eq[String](String.from_array([0; 0; 0; 0]), blank.trim(8, 12))
    h.assert_eq[String]("DIRC\x00\x00\x00\x02", blank.trim(0, 8))
    h.assert_eq[String](_Sha1(blank.trim(0, 12))?, blank.trim(12))
    h.assert_true(_WriteIndex(31)(root._store(), empty.id) is InvalidData)
    h.assert_eq[String](blank, WriteIndex.from_paths([]) as String)
    h.assert_error({()? => _WriteIndex(31).from_rows([])? })
    h.assert_eq[String](blank, _WriteIndex(32).from_rows([])?.clone())
    let one = _Object(2, "100755 a\x00" + blob.id)?
    let snap = _DiffFixture(one, [])?
    let encoded = snap.index_bytes() as String
    let single = snap.leaves() as Array[TreeLeaf] val
    h.assert_eq[String](encoded, WriteIndex.from_paths(single) as String)
    h.assert_eq[USize](96, encoded.size())
    h.assert_eq[String](String.from_array([0; 0; 0; 1]), encoded.trim(8, 12))
    for byte in encoded.trim(12, 38).values() do h.assert_eq[U8](0, byte) end
    for byte in encoded.trim(40, 52).values() do h.assert_eq[U8](0, byte) end
    h.assert_eq[U8](0x81, encoded(38)?)
    h.assert_eq[U8](0xed, encoded(39)?)
    h.assert_eq[String](blob.id, encoded.trim(52, 72))
    h.assert_eq[String]("\x00\x01a\x00", encoded.trim(72, 76))
    h.assert_true(_WriteIndex(95)(snap._store(), one.id) is InvalidData)
    let exact = _WriteIndex(96)(snap._store(), one.id) as String ref
    h.assert_true(encoded == exact)
    let two = _Object(2, one.body + "100644 b\x00" + blob.id)?
    let pair = _DiffFixture(two, [])?._store()
    h.assert_true(_WriteIndex(159)(pair, two.id) is InvalidData)
    let both = _WriteIndex(160)(pair, two.id) as String ref
    h.assert_eq[USize](160, both.size())
    let nested = _Object(2, "40000 d\x00" + one.id + "40000 e\x00" + empty.id)?
    let missing = _DiffFixture(nested, [one])?
    h.assert_true(missing.index_bytes() is MissingObject)
    let full = _DiffFixture(nested, [one; empty])?
    let entries = _StagingIndex(full.index_bytes() as String)
      as Array[IndexEntry] val
    h.assert_eq[USize](1, entries.size())
    h.assert_eq[String]("d/a", entries(0)?.path)
    h.assert_eq[String]("100755", entries(0)?.mode)
    h.assert_eq[String](_Hex(blob.id), entries(0)?.id.hex)
    h.assert_eq[U8](0, entries(0)?.stage)
    let zero = _Hex.decode(_Names.zero())?
    let invalid = _Object(2, "100644 a\x00" + zero)?
    h.assert_true(_DiffFixture(invalid, [])?.index_bytes() is InvalidData)
    let bad = _DiffFixture(invalid, [])?.leaves() as Array[TreeLeaf] val
    h.assert_true(WriteIndex.from_paths(bad) is InvalidRequest)
    for n in [as USize: 2; 3; 4; 5; 6; 7; 8; 4094; 4095; 4096; 4097].values() do
      let path = recover val String.from_array(Array[U8].init('x', n)) end
      let tree = _Object(2, "100644 " + path + "\x00" + blob.id)?
      let result = _DiffFixture(tree, [])?.index_bytes()
      if n == 4097 then
        h.assert_true(result is InvalidData)
      else
        let data = result as String
        let leaf = TreeLeaf(path, single(0)?.entry.id, "100644")?
        h.assert_eq[String](data, WriteIndex.from_paths([leaf]) as String)
        let rows = _StagingIndex(data) as Array[IndexEntry] val
        h.assert_eq[String](path, rows(0)?.path)
        if n == 2 then h.assert_eq[USize](104, data.size()) end
      end
    end
    let id = single(0)?.entry.id
    _edits(h, single, id, snap.commit)?
    _conflicts(h, id, snap.commit)?
    _count(h, id)?

  fun _edits(
    h: TestHelper,
    original: Array[TreeLeaf] val,
    id: ObjectId,
    other: ObjectId)
    ?
  =>
    let raw: String = "x/" + String.from_array([255]) + "\t\n"
    let leaves: Array[TreeLeaf] = original.clone()
    leaves(0)? = TreeLeaf("a", other, "160000")?
    leaves
      .> push(TreeLeaf("b", other, "100644")?)
      .> push(TreeLeaf("q/z", id, "100755")?)
      .> push(TreeLeaf("x/a", id, "100644")?)
      .> push(TreeLeaf(raw, id, "120000")?)
      .> push(TreeLeaf("y/z", other, "100644")?)
      .delete(1)?
    let bytes = WriteIndex.from_paths(leaves) as String
    let reversed = WriteIndex.from_paths(leaves.reverse()) as String
    h.assert_eq[String](bytes, reversed)
    let rows = _StagingIndex(bytes) as Array[IndexEntry] val
    h.assert_eq[USize](5, rows.size())
    for (i, leaf) in leaves.pairs() do
      let row = rows(i)?
      h.assert_eq[String](leaf.path, row.path)
      h.assert_eq[String](leaf.entry.mode, row.mode)
      h.assert_true(leaf.entry.id == row.id)
      h.assert_eq[U8](0, row.stage)
      h.assert_false(row.intent_to_add or row.assume_valid or row.skip_worktree)
    end

  fun _conflicts(h: TestHelper, id: ObjectId, other: ObjectId) ? =>
    let pool = Array[TreeLeaf]
    let paths =
      [ "0/x"; "p/a"; "p/a!"; "p/a."; "p/a./x"; "p/a/b"; "p/a/c"; "p/a0"
        "p/ab/x"; "q" ]
    for path in paths.values() do pool.push(TreeLeaf(path, id, "100644")?) end
    let a = pool(1)?
    let same = TreeLeaf(a.path, other, "160000")?
    h.assert_true(WriteIndex.from_paths([a; a]) is InvalidRequest)
    h.assert_true(WriteIndex.from_paths([a; pool(0)?; same]) is InvalidRequest)
    for mask in Range[USize].till(0, USize(1) << pool.size()) do
      let leaves = Array[TreeLeaf]
      var conflict = false
      for (i, leaf) in pool.pairs() do
        if (mask and (USize(1) << i)) == 0 then continue end
        for prev in leaves.values() do
          if leaf.path.at(prev.path + "/") or prev.path.at(leaf.path + "/") then
            conflict = true
          end
        end
        leaves.push(leaf)
      end
      for input in [leaves; leaves.reverse()].values() do
        let saved: Array[TreeLeaf] = input.clone()
        let result = WriteIndex.from_paths(input)
        let order = if input is leaves then "forward" else "reverse" end
        h.assert_eq[Bool](
          conflict, result is InvalidRequest, mask.string() + " " + order)
        h.assert_eq[USize](saved.size(), input.size())
        for (j, item) in saved.pairs() do h.assert_true(input(j)? is item) end
      end
    end

  fun _count(h: TestHelper, id: ObjectId) ? =>
    // The flat index can describe more directories than a tree walk allows.
    let leaves = Array[TreeLeaf](100_001)
    for i in Range[USize].till(0, 100_000) do
      leaves.push(TreeLeaf(i.string() + "/x", id, "100644")?)
    end
    let data = WriteIndex.from_paths(leaves) as String
    let rows = _StagingIndex(data) as Array[IndexEntry] val
    h.assert_eq[USize](100_000, rows.size())
    h.assert_eq[String]("0/x", rows(0)?.path)
    h.assert_eq[String]("99999/x", rows(99_999)?.path)
    leaves.push(TreeLeaf("more", id, "100644")?)
    h.assert_true(WriteIndex.from_paths(leaves) is InvalidRequest)
