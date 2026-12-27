use "collections"
use "files"
use "pony_test"

class \nodoc\ iso _TestStagingIndex is UnitTest
  fun name(): String => "git/staging-index"

  fun _index(version: USize, count: USize, records: String): String ? =>
    let data: String =
      "DIRC" + _IndexFixture.word(version) + _IndexFixture.word(count) + records
    data + _Sha1(data)?

  fun _record(
    tail: String,
    mode: USize = 0x81a4,
    raw: String = "01234567890123456789")
    : String
  =>
    let block = _IndexFixture.word(0)
    let zeros: String = block + block + block
    zeros + zeros + _IndexFixture.word(mode) + zeros + raw + tail

  fun apply(h: TestHelper) ? =>
    let flag: String = recover val String .> push(0x80) end
    let first = _record(flag + "\x01a\x00")
    let second = _record("\x40\x01\x40\x00b\x00\x00\x00\x00\x00\x00\x00")
    let third = _record("\x40\x01\x20\x00c\x00\x00\x00\x00\x00\x00\x00")
    let three = _index(3, 3, first + second + third)?
    _access(h, three)?
    _lengths(h)?
    _paths(h)?
    let items = _StagingIndex(three, 3, 3) as Array[IndexEntry] val
    h.assert_eq[USize](3, items.size())
    h.assert_true(items(0)?.assume_valid)
    h.assert_true(items(1)?.skip_worktree)
    h.assert_true(items(2)?.intent_to_add)
    h.assert_false(items(1)?.intent_to_add)
    h.assert_false(items(2)?.skip_worktree)
    h.assert_false(items(2)?.assume_valid)
    h.assert_true(_StagingIndex(three, 2) is InvalidData)
    h.assert_true(_StagingIndex(three, 3, 2) is InvalidData)

    let v4 = _record("\x10\x03\x00a/x\x00")
    let next = _record("\x20\x03\x00\x00")
    let last = _record("\x00\x03\x01y\x00")
    let packed = _index(4, 3, v4 + next + last)?
    let decoded = _StagingIndex(packed, 9) as Array[IndexEntry] val
    h.assert_eq[String]("a/x", decoded(1)?.path)
    h.assert_eq[U8](2, decoded(1)?.stage)
    h.assert_eq[String]("a/y", decoded(2)?.path)
    h.assert_true(_StagingIndex(packed, 8) is InvalidData)
    h.assert_true(_StagingIndex(_index(4, 1, last)?) is InvalidData)
    h.assert_true(_StagingIndex(_index(4, 2, next + v4)?) is Unsupported)
    h.assert_true(_StagingIndex(_index(4, 2, v4 + v4)?) is InvalidData)
    h.assert_error({()? => _Cursor("\x00").distance()? })

    let stage = _record("\x10\x01a\x00")
    let back = _record("\x20\x01a\x00")
    let invalid_pairs =
      [as String: first + first; first + stage; back + stage; stage + stage]
    for pair in invalid_pairs.values() do
      h.assert_true(_StagingIndex(_index(2, 2, pair)?) is InvalidData)
    end
    h.assert_true(_StagingIndex(_index(3, 2, second + first)?) is InvalidData)

    let zero = _IndexFixture.word(0)
    let blank: String = zero + zero + zero + zero + zero
    let normal = "\x00\x01a\x00"
    for bad in
      [ second; _record(normal, 0x81ff); _record(normal, 0x81a4, blank)
        _record("\x00\x02a\x00"); _record("\x00\x01.\x00")
        _record("\x00\x02ab\x00\x01\x00\x00\x00\x00\x00\x00")
        _record("\x00\x01a"); "short" ].values()
    do
      h.assert_true(_StagingIndex(_index(2, 1, bad)?) is InvalidData)
    end
    let unterminated = _record("\x00\x01\x00a")
    h.assert_true(_StagingIndex(_index(4, 1, unterminated)?) is InvalidData)
    let invalid = _record("\x40\x01\x00\x01b\x00\x00\x00\x00\x00\x00\x00")
    h.assert_true(_StagingIndex(_index(3, 1, invalid)?) is InvalidData)
    let sparse = _record(normal, 0x4000)
    h.assert_true(_StagingIndex(_index(3, 1, sparse)?) is Unsupported)
    let optional = _index(2, 1, first + "TEST" + _IndexFixture.word(1) + "x")?
    let rows = _StagingIndex(optional) as Array[IndexEntry] val
    h.assert_eq[USize](1, rows.size())
    h.assert_true(_StagingIndex(_index(2, 0, "link" + zero)?) is Unsupported)
    h.assert_true(_StagingIndex(_index(2, 0, "TEST")?) is InvalidData)
    let short: String = "TEST" + _IndexFixture.word(2) + "x"
    h.assert_true(_StagingIndex(_index(2, 0, short)?) is InvalidData)
    let wrong: String = "dirc" + _IndexFixture.word(2) + zero
    h.assert_true(_StagingIndex(wrong + _Sha1(wrong)?) is InvalidData)
    h.assert_true(_StagingIndex(_index(1, 0, "")?) is Unsupported)
    h.assert_true(_StagingIndex(_index(5, 0, "")?) is Unsupported)
    h.assert_true(_StagingIndex("DIRC" + zero + zero + blank) is Unsupported)

  fun _lengths(h: TestHelper) ? =>
    let flags = String.from_array([0x0f; 0xff; 0])
    for n in [as USize: 4094; 4095; 4096; 4097].values() do
      let path = recover val String.from_array(Array[U8].init('a', n)) end
      let row = _record(flags + path + "\x00")
      let result = _StagingIndex(_index(4, 1, row)?)
      if (n == 4095) or (n == 4096) then
        let entries = result as Array[IndexEntry] val
        h.assert_eq[String](path, entries(0)?.path)
      else
        h.assert_true(result is InvalidData)
      end
    end
    let prefix = recover val String.from_array(Array[U8].init('x', 4095)) end
    let base = _record(flags + prefix + "\x00")
    let exact = _index(4, 2, base + _record(flags + "y\x00"))?
    let full = _StagingIndex(exact) as Array[IndexEntry] val
    h.assert_eq[USize](4096, full(1)?.path.size())
    let over = _index(4, 2, base + _record(flags + "yz\x00"))?
    h.assert_true(_StagingIndex(over) is InvalidData)

  fun _access(h: TestHelper, data: String) ? =>
    let auth = FileAuth(h.env.root)
    let temp = FilePath.mkdtemp(auth, "tmp.git.")?
    try
      let caps =
        recover val
          FileCaps .> set(FileRead) .> set(FileStat) .> set(FileLookup)
        end
      let dir = FilePath(auth, temp.path, caps)
      let empty = OpenRepository.staged_tree(dir) as StagedTree
      h.assert_eq[USize](1, empty.objects.size())
      h.assert_true(empty.objects(0)? is empty.root)
      h.assert_true(empty.root.kind is TreeKind)
      h.assert_eq[String]("", empty.root.body)
      let missing_id = OpenRepository.staged_tree_id(dir) as ObjectId
      h.assert_true(empty.root.id == missing_id)
      _IndexFixture.write(temp, "index", data)?
      let tree = OpenRepository.staged_tree_id(dir) as ObjectId
      let raw = "01234567890123456789"
      let body: String = "100644 a\x00" + raw + "100644 b\x00" + raw
      h.assert_eq[String](_Hex(_Object(2, body)?.id), tree.hex)
      let staged = OpenRepository.staged_tree(dir) as StagedTree
      h.assert_eq[USize](1, staged.objects.size())
      h.assert_true(staged.objects(0)? is staged.root)
      h.assert_true(staged.root.kind is TreeKind)
      h.assert_eq[String](body, staged.root.body)
      h.assert_true(tree == staged.root.id)
      let entries = OpenRepository.index(dir) as Array[IndexEntry] val
      h.assert_eq[USize](3, entries.size())
      for missing in [FileRead; FileStat; FileLookup].values() do
        let rights = recover val FileCaps .> all() .> unset(missing) end
        let denied = FilePath(auth, temp.path, rights)
        h.assert_true(OpenRepository.index(denied) is ReadFailed)
        h.assert_true(OpenRepository.staged_tree_id(denied) is ReadFailed)
        h.assert_true(OpenRepository.staged_tree(denied) is ReadFailed)
      end
    else
      error
    then
      h.assert_true(temp.remove())
    end

  fun _paths(h: TestHelper) ? =>
    for path in
      [ ""; "."; ".."; "/a"; "a/"; "a//b"; "b/."; "a/../b"; "a/.GiT/b"
        ".git"; "a\x00b" ].values()
    do
      h.assert_error({()? => _Path.validate(path)? })
    end
    let parts = recover iso String end
    for i in Range[USize].till(0, 63) do parts.append("a/") end
    let prefix: String = consume parts
    _Path.validate(prefix + ".gix")?
    _Path.validate("a/..b/.c/....")?
    h.assert_error({()? => _Path.validate(prefix + "a/b")? })
