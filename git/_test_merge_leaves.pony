use "collections"
use "pony_test"

primitive \nodoc\ _MergeLeaf
  fun apply(path: String, state: USize = 1): TreeLeaf ? =>
    let mode = [""; "100644"; "100755"; "100644"; "120000"; "160000"](state)?
    let body = if state == 3 then "B" elseif state == 5 then "C" else "A" end
    TreeLeaf(path, ObjectId.from_body(BlobKind, body)?, mode)?

  fun list(state: USize): Array[TreeLeaf] ? =>
    let rows = Array[TreeLeaf]
    if state > 0 then rows.push(apply("path", state)?) end
    rows

  fun check(
    h: TestHelper,
    base: Array[TreeLeaf],
    left: Array[TreeLeaf],
    right: Array[TreeLeaf],
    expected: Array[TreeLeaf],
    label: String = "")
    ?
  =>
    let saved =
      [as Array[TreeLeaf] val: base.clone(); left.clone(); right.clone()]
    for (l, r) in [(left, right); (right, left)].values() do
      let actual = MergeLeaves(base, l, r) as Array[TreeLeaf] val
      h.assert_eq[USize](expected.size(), actual.size(), label)
      for (i, want) in expected.pairs() do
        let got = actual(i)?
        h.assert_eq[String](want.path, got.path, label)
        h.assert_eq[String](want.entry.mode, got.entry.mode, label)
        h.assert_eq[String](want.entry.id.hex, got.entry.id.hex, label)
      end
      for (i, input) in [base; left; right].pairs() do
        h.assert_eq[USize](saved(i)?.size(), input.size(), label)
        for (j, row) in saved(i)?.pairs() do
          h.assert_is[TreeLeaf](row, input(j)?, label)
        end
      end
    end

  fun conflict(
    h: TestHelper,
    base: Array[TreeLeaf],
    left: Array[TreeLeaf],
    right: Array[TreeLeaf],
    path: String,
    child: (String | None) = None)
    ?
  =>
    for (l, r) in [(left, right); (right, left)].values() do
      let result = MergeLeaves(base, l, r) as PathConflict
      h.assert_eq[String](path, result.path)
      match child
      | let name: String =>
        h.assert_eq[String](name, result.descendant as String)
      else
        h.assert_true(result.descendant is None)
      end
      h.assert_eq[String]("The tree changes conflict.", result.string())
    end

class \nodoc\ iso _TestMergeLeaves is UnitTest
  fun name(): String => "git/merge-leaves"

  fun apply(h: TestHelper) ? =>
    for a in Range[USize].till(0, 6) do
      for b in Range[USize].till(0, 6) do
        for c in Range[USize].till(0, 6) do
          let base = _MergeLeaf.list(a)?
          let left = _MergeLeaf.list(b)?
          let right = _MergeLeaf.list(c)?
          let key: String = a.string() + b.string() + c.string()
          match (a == b, a == c, b == c)
          | (false, false, false) =>
            _MergeLeaf.conflict(h, base, left, right, "path")?
          | (false, true, false) =>
            _MergeLeaf.check(h, base, left, right, _MergeLeaf.list(b)?, key)?
          else
            _MergeLeaf.check(h, base, left, right, _MergeLeaf.list(c)?, key)?
          end
        end
      end
    end
    _compose(h)?
    let x = _MergeLeaf("x")?
    let y = _MergeLeaf("y")?
    let z = _MergeLeaf("z")?
    _MergeLeaf.check(h, [x], [y], [z], [y; z])?
    _MergeLeaf.check(h, [x], [], [z], [z])?

  fun _compose(h: TestHelper) ? =>
    let paths = ["a."; "a/b"; "a0"; "c/b"; "z\t"; String.from_array([255])]
    let edits =
      [ as (USize, USize, USize, USize):
        (1, 0, 1, 0); (1, 2, 1, 2); (0, 0, 4, 4); (0, 5, 5, 5)
        (2, 2, 3, 3); (1, 1, 1, 1)]
    for offset in Range[USize].till(0, edits.size()) do
      let rows =
        [ Array[TreeLeaf]; Array[TreeLeaf]
          Array[TreeLeaf]; Array[TreeLeaf] ]
      for (i, path) in paths.pairs() do
        (let a, let b, let c, let result) = edits((i + offset) % edits.size())?
        for (j, state) in [a; b; c; result].pairs() do
          if state > 0 then rows(j)?.push(_MergeLeaf(path, state)?) end
        end
      end
      rows(0)?.reverse_in_place()
      rows(2)?.reverse_in_place()
      let key = offset.string()
      _MergeLeaf.check(h, rows(0)?, rows(1)?, rows(2)?, rows(3)?, key)?
    end

class \nodoc\ iso _TestMergeShape is UnitTest
  fun name(): String => "git/merge-leaves/shape"

  fun apply(h: TestHelper) ? =>
    let a = _MergeLeaf("p/a")?
    let dot = _MergeLeaf("p/a.")?
    let x = _MergeLeaf("p/a./x")?
    let b = _MergeLeaf("p/a/b")?
    let c = _MergeLeaf("p/a/c")?
    let n = _MergeLeaf("p/a0")?
    _MergeLeaf.conflict(h, [], [a], [b], a.path, b.path)?
    _MergeLeaf.conflict(h, [], [x; a], [c; dot; b], a.path, b.path)?
    _MergeLeaf.check(h, [], [a], [n; dot], [a; dot; n])?
    _MergeLeaf.check(h, [a], [b], [a], [b])?
    _MergeLeaf.check(h, [b], [a], [b], [a])?
    let left = [_MergeLeaf("z")?; a; _MergeLeaf("y")?]
    let right = [_MergeLeaf("z", 2)?; b; _MergeLeaf("y", 3)?]
    _MergeLeaf.conflict(h, [], left, right, "y")?

    let zero = _Object(2, "100644 z\x00" + _Hex.decode(_Names.zero())?)?
    let bad = _DiffFixture(zero, [])?.leaves() as Array[TreeLeaf] val
    let sets = [[a; a]; [a; _MergeLeaf(a.path, 2)?]; [b; dot; a]; [bad(0)?]]
    for invalid in sets.values() do
      h.assert_true(MergeLeaves(invalid, [], []) is InvalidRequest)
      h.assert_true(MergeLeaves([], invalid, []) is InvalidRequest)
      h.assert_true(MergeLeaves([], [], invalid) is InvalidRequest)
      let one = _MergeLeaf("!", 1)?
      let two = _MergeLeaf("!", 2)?
      invalid.push(_MergeLeaf("!", 3)?)
      h.assert_true(MergeLeaves(invalid, [one], [two]) is InvalidRequest)
      h.assert_true(MergeLeaves([one], invalid, [two]) is InvalidRequest)
      h.assert_true(MergeLeaves([one], [two], invalid) is InvalidRequest)
    end

class \nodoc\ iso _TestMergeLeafLimits is UnitTest
  fun name(): String => "git/merge-leaves/limits"

  fun apply(h: TestHelper) ? =>
    let id = _MergeLeaf("a")?.entry.id
    let more = _MergeLeaf("!")?
    for count in [as USize: 100_000; 4096].values() do
      let rows = Array[TreeLeaf](count)
      let padding: String = "x".mul(4096)
      for i in Range[USize].till(0, count) do
        let num = (100_000 + i).string()
        let path: String =
          if count == 4096 then num + padding.trim(num.size()) else num end
        rows.push(TreeLeaf(path, id, "100644")?)
      end
      let result = MergeLeaves([], rows, [more]) as Array[TreeLeaf] val
      h.assert_eq[USize](count + 1, result.size())
      h.assert_eq[String](more.path, result(0)?.path)
      rows.push(more)
      h.assert_true(MergeLeaves(rows, [], []) is InvalidRequest)
      h.assert_true(MergeLeaves([], rows, []) is InvalidRequest)
      h.assert_true(MergeLeaves([], [], rows) is InvalidRequest)
    end
