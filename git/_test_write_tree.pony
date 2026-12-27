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
