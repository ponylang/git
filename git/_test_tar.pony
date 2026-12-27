use "pony_test"
use "collections"

class \nodoc\ iso _TestTar is UnitTest
  fun name(): String => "git/tar"

  fun apply(h: TestHelper) ? =>
    let empty = _Object(2, "")?
    let blank = _DiffFixture(empty, [])?
    _check_size(h, blank, empty, 1024)?
    let root = _Object(2, "40000 a\x00" + empty.id)?
    _check_size(h, _DiffFixture(root, [empty])?, root, 1536)?
    let blob = _Object(3, _fill(1, 255) + "\x00x")?
    let dir_body: String =
      "40000 empty\x00" + empty.id + "100755 run\x00" + blob.id
    let dir = _Object(2, dir_body)?
    let tree_body: String =
      "100644 a\x00" + blob.id + "40000 b\x00" + dir.id + "40000 c\x00" + dir.id
    let tree = _Object(2, tree_body)?
    let snap = _DiffFixture(tree, [blob; empty; dir])?
    let tar = _check_size(h, snap, tree, 6144)?
    _header(h, tar, 0, "b", '5', true, 0)?
    _header(h, tar, 512, "b/empty", '5', true, 0)?
    _header(h, tar, 1024, "c", '5', true, 0)?
    _header(h, tar, 1536, "c/empty", '5', true, 0)?
    _header(h, tar, 2048, "a", '0', false, 3)?
    _header(h, tar, 3072, "b/run", '0', true, 3)?
    _header(h, tar, 4096, "c/run", '0', true, 3)?
    for i in [as USize: 2560; 3584; 4608].values() do
      h.assert_eq[String](blob.body, tar.trim(i, i + 3))
    end
    let other_body: String =
      "tree " + _Hex(tree.id) +
      "\nauthor B <b@a> 8 +0000\ncommitter B <b@a> 9 +0000\n\nother"
    let other = _Object(1, other_body)?
    let items = recover val [other; tree; blob; empty; dir] end
    let another = _Fixture.snapshot(other, items)?
    h.assert_eq[String](tar, another.tar_bytes() as String)
    _blocks(h)?
    _names(h)?
    _errors(h)?

  fun _check_size(h: TestHelper, snap: Snapshot, root: _Object, size: USize)
    : String ?
  =>
    let data = snap.tar_bytes() as String
    h.assert_eq[USize](size, data.size())
    h.assert_eq[String](data, snap.tar_bytes() as String)
    h.assert_eq[String](_fill(1024), data.trim(size - 1024))
    let plan = _Export(snap._store())
    h.assert_true((plan.tar_bytes(root.id, size) as String ref) == data)
    let short = _Export(snap._store())
    h.assert_true(short.tar_bytes(root.id, size - 1) is InvalidData)
    data

  fun _fill(n: USize, byte: U8 = 0): String =>
    recover val String.from_array(Array[U8].init(byte, n)) end

  fun _header(
    h: TestHelper,
    tar: String,
    offset: USize,
    path: String,
    kind: U8,
    executable: Bool,
    size: USize,
    prefix: String = "")
    ?
  =>
    let block = tar.trim(offset, offset + 512)
    h.assert_eq[String](path + _fill(100 - path.size()), block.trim(0, 100))
    h.assert_eq[String](prefix + _fill(167 - prefix.size()), block.trim(345))
    let mode = if executable then "0000755\x00" else "0000644\x00" end
    h.assert_eq[String](mode, block.trim(100, 108))
    h.assert_eq[String]("0000000\x00", block.trim(108, 116))
    h.assert_eq[String]("0000000\x00", block.trim(116, 124))
    h.assert_eq[USize](size, block.trim(124, 135).usize(8)?)
    h.assert_eq[U8](0, block(135)?)
    h.assert_eq[String]("00000000000\x00", block.trim(136, 148))
    h.assert_eq[String]("\x00 ", block.trim(154, 156))
    h.assert_eq[U8](kind, block(156)?)
    h.assert_eq[String](_fill(100), block.trim(157, 257))
    h.assert_eq[String]("ustar\x0000", block.trim(257, 265))
    h.assert_eq[String](_fill(80), block.trim(265, 345))
    var sum: USize = 8 * 32
    for byte in block.trim(0, 148).values() do sum = sum + byte.usize() end
    for byte in block.trim(156).values() do sum = sum + byte.usize() end
    h.assert_eq[USize](sum, block.trim(148, 154).usize(8)?)

  fun _blocks(h: TestHelper) ? =>
    let sentinel = _Object(3, "sentinel")?
    for n in Range[USize].till(0, 1026) do
      let raw: String = if n == 0 then "" else _fill(n - 1) + _fill(1, 255) end
      let blob = _Object(3, raw)?
      let tree_body: String =
        "100644 a\x00" + blob.id + "100644 b\x00" + sentinel.id
      let tree = _Object(2, tree_body)?
      let snap = _DiffFixture(tree, [blob; sentinel])?
      let tar = snap.tar_bytes() as String
      let next = 512 + (((n + 511) / 512) * 512)
      h.assert_eq[USize](next + 2048, tar.size())
      _header(h, tar, 0, "a", '0', false, n)?
      h.assert_eq[String](raw, tar.trim(512, 512 + n))
      h.assert_eq[String](_fill(next - 512 - n), tar.trim(512 + n, next))
      _header(h, tar, next, "b", '0', false, 8)?
      h.assert_eq[String](sentinel.body, tar.trim(next + 512, next + 520))
      h.assert_eq[String](_fill(1528), tar.trim(next + 520))
    end

  fun _path(parts: Array[String] box, directory: Bool)
    : (String | GitError) ?
  =>
    let objects = Array[_Object]
    var item = if directory then _Object(2, "")? else _Object(3, "")? end
    var mode = if directory then "40000 " else "100644 " end
    var i = parts.size()
    while i > 0 do
      i = i - 1
      objects.push(item)
      item = _Object(2, mode + parts(i)? + "\x00" + item.id)?
      mode = "40000 "
    end
    _DiffFixture(item, objects)?.tar_bytes()

  fun _names(h: TestHelper) ? =>
    let a = _fill(80, 255)
    let b = _fill(74, 255)
    let c = _fill(50, 'c')
    let d = _fill(49, 'd')
    let raw: String = "x\né" + _fill(1, 255) + _fill(95, 'a')
    for directory in [true; false].values() do
      let kind: U8 = if directory then '5' else '0' end
      let single = _path([raw], directory)? as String
      _header(h, single, 0, raw, kind, directory, 0)?
      let shortest = _path(["a"; raw], directory)? as String
      _header(h, shortest, 512, raw, kind, directory, 0, "a")?
      h.assert_true(_path([raw + "b"], directory)? is Unsupported)
      for i in Range[USize].till(73, 76) do
        let middle = _fill(i, 255)
        for n in Range[USize].till(98, 103) do
          let leaf = _fill(n, 255)
          let result = _path([a; middle; leaf], directory)?
          if (i <= 74) and (n <= 100) then
            let base: String = a + "/" + middle
            _header(h, result as String, 1024, leaf, kind, directory, 0, base)?
          else
            h.assert_true(result is Unsupported)
          end
        end
      end
      let split = _path([a; b; c; d], directory)? as String
      _header(h, split, 1536, c + "/" + d, kind, directory, 0, a + "/" + b)?
      h.assert_true(_path([a; b; c; c], directory)? is Unsupported)
      let right = _path([c; c; "x"], directory)? as String
      _header(h, right, 1024, "x", kind, directory, 0, c + "/" + c)?
    end
    h.assert_true(_path([raw + "b"; "x"], false)? is Unsupported)
    let deep = Array[String].init("a", 64)
    h.assert_eq[USize](33792, (_path(deep, false)? as String).size())
    deep.push("a")
    h.assert_true(_path(deep, false)? is Unsupported)

  fun _errors(h: TestHelper) ? =>
    let blob = _Object(3, "a")?
    for key in ["120000 a"; "160000 a"; "100644 a\\b"].values() do
      let root = _Object(2, key + "\x00" + blob.id)?
      h.assert_true(_DiffFixture(root, [])?.tar_bytes() is Unsupported)
    end
    let long_body: String =
      "100644 a\x00" + blob.id + "100644 " + _fill(101, 'z') + "\x00" + blob.id
    let long = _Object(2, long_body)?
    h.assert_true(_DiffFixture(long, [blob])?.tar_bytes() is Unsupported)
    let tree = _Object(2, "40000 a\x00" + blob.id)?
    h.assert_true(_DiffFixture(tree, [])?.tar_bytes() is MissingObject)
    h.assert_true(_DiffFixture(tree, [blob])?.tar_bytes() is InvalidData)
    let file = _Object(2, "100644 a\x00" + blob.id)?
    h.assert_true(_DiffFixture(file, [])?.tar_bytes() is MissingObject)
    let bad = _Object(2, file.body + "invalid")?
    h.assert_true(_DiffFixture(bad, [blob])?.tar_bytes() is InvalidData)
