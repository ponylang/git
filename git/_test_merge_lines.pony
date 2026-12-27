use "collections"
use "pony_test"

class \nodoc\ iso _TestMergeLines is UnitTest
  fun name(): String => "git/merge-lines"

  fun apply(h: TestHelper) ? =>
    _pairs(h)?
    let inputs = [""; "a"; "a\n"; "\n"; "a\na\n"; "b\n\nc"]
    for (i, a) in inputs.pairs() do
      for (j, b) in inputs.pairs() do
        let key: String = i.string() + "/" + j.string()
        _check(h, a, a, b, b, key)?
        _check(h, a, b, b, b, key)?
      end
    end
    let base = "a\nb\nc\nd\ne\n"
    _check(h, base, "A\nb\nc\nd\nE\n", "a\nb\nC\nd\ne\n", "A\nb\nC\nd\nE\n")?
    for (k, middle) in ["X\n"; ""; "X\nc\n"].pairs() do
      let both: String = "a\nb\n" + middle + "d\n"
      _check(
        h,
        base,
        "prefix\n" + both + "e\n",
        both + "E\n",
        "prefix\n" + both + "E\n",
        k.string())?
    end
    _check(h, base, "p\na\nb\nX\nd\ne\n", "a\nb\nY\nd\nE\n", LineConflict)?
    let raw = String.from_array([0; 255; 13; 10])
    _check(
      h,
      "a\n" + raw + "b\n",
      "A\r\n" + raw + "b\n",
      "a\n" + raw + "b",
      "A\r\n" + raw + "b")?
    _check(h, "", "\x00A", "\x00B", LineConflict)?
    // These examples characterize the current alignment in DiffLines.
    _check(h, "a\na\na\n", "a\na\n", "X\na\na\n", "X\na\n")?
    _check(h, base, "b\nc\na\nd\ne\n", "b\nc\nd\ne\na\n", "b\nc\na\nd\ne\na\n")?
    _limits(h)?

  fun _check(
    h: TestHelper,
    base: String,
    left: String,
    right: String,
    expected: (String | LineConflict | InvalidData),
    case_id: String = "",
    loc: SourceLoc = __loc)
    ?
  =>
    for (order, actual) in
      [ ("left first", MergeLines(base, left, right))
        ("right first", MergeLines(base, right, left))].values()
    do
      let ok =
        match (expected, actual)
        | (let want: String, let got: String) => want == got
        else actual is expected
        end
      if not h.assert_true(ok, order + " " + case_id, loc) then error end
    end

  fun _pairs(h: TestHelper) ? =>
    // Each edit occupies the gaps at both ends and all gaps between.
    let base = "a\nbb\nccc\ndddd\n"
    let offsets: Array[USize] = [0; 2; 5; 9; 14]
    let edits = Array[(USize, USize, USize, String, String)]
    for (i, lo) in offsets.pairs() do
      var gaps: USize = 0
      for j in Range[USize].till(i, offsets.size()) do
        let hi = offsets(j)?
        gaps = gaps or (1 << j)
        for text in [""; "X\n"; "YY\n"].values() do
          if (i == j) and (text == "") then continue end
          let body: String = base.trim(0, lo) + text + base.trim(hi)
          edits.push((lo, hi, gaps, text, body))
        end
      end
    end
    for (i, (lo, hi, gaps, text, left)) in edits.pairs() do
      for j in Range[USize].till(i, edits.size()) do
        (let start, let stop, let mask, let insert, let right) = edits(j)?
        let case_id: String = i.string() + "/" + j.string()
        if i == j then
          _check(h, base, left, right, left, case_id)?
        elseif (mask and gaps) != 0 then
          _check(h, base, left, right, LineConflict, case_id)?
        else
          let expected: String =
            base.trim(0, lo) + text + base.trim(hi, start) + insert +
              base.trim(stop)
          _check(h, base, left, right, expected, case_id)?
        end
      end
    end

  fun _limits(h: TestHelper) ? =>
    for (byte, limit) in
      [as (U8, USize): (10, 100_000); (97, 16_777_216)].values()
    do
      let over =
        String.from_array(recover val Array[U8].init(byte, limit + 1) end)
      let exact = over.trim(0, limit)
      _check(h, exact, exact, exact, exact, limit.string())?
      _check(h, over, "", "", InvalidData, limit.string())?
      _check(h, "", "", over, InvalidData, limit.string())?
    end
    let far: String = "b\n".mul(2050)
    _check(h, "a\n", "a\n", far, InvalidData)?
    _check(h, "a\n", far, far, InvalidData)?
    let head: String = "l\n".mul(50_000)
    let tail: String = "r\n".mul(50_000)
    let body: String = head + "a\n" + tail
    _check(h, "a\n", head + "a\n", "a\n" + tail, body)?
    h.assert_true(MergeLines(body, body, body) is InvalidData)

class \nodoc\ iso _TestMergeBytes is UnitTest
  fun name(): String => "git/merge-lines/bytes"

  fun apply(h: TestHelper) ? =>
    let base = "anchor\n"
    let head: String = "a".mul(8_388_607) + "\n"
    let tail: String = "b".mul(8_388_608)
    let left: String = head + base
    let right: String = base + tail
    for result in
      [MergeLines(base, left, right); MergeLines(base, right, left)].values()
    do
      let merged = result as String
      h.assert_eq[USize](left.size() + tail.size(), merged.size())
      h.assert_true(merged.at(left))
      h.assert_true(merged.at(tail, left.size().isize()))
      h.assert_true(MergeLines(merged, left, right) is InvalidData)
    end
