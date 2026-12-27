use "collections"
use "pony_test"

class \nodoc\ iso _TestDiffLines is UnitTest
  fun name(): String => "git/diff-lines"

  fun apply(h: TestHelper) ? =>
    _numstat(h)?
    let old = "a\nb\nc\nd\n"
    let fresh = "x\na\ny\nz\nc\n"
    let forward = DiffLines(old, fresh) as Array[LineChange] val
    let backward = DiffLines(fresh, old) as Array[LineChange] val
    h.assert_eq[USize](3, forward.size())
    h.assert_eq[USize](3, backward.size())
    _range(h, forward(0)?.before, 0, 0, "")
    _range(h, forward(0)?.after, 0, 1, "x\n")
    _range(h, forward(1)?.before, 1, 1, "b\n")
    _range(h, forward(1)?.after, 2, 2, "y\nz\n")
    _range(h, forward(2)?.before, 3, 1, "d\n")
    _range(h, forward(2)?.after, 5, 0, "")
    for (i, change) in forward.pairs() do
      let a = change.before
      let b = change.after
      _range(h, backward(i)?.before, b.offset, b.count, b.bytes)
      _range(h, backward(i)?.after, a.offset, a.count, a.bytes)
    end
    let tail = "\n\nx\r\x00\xff"
    _one(h, "", 0, tail, 3)?
    _one(h, tail, 3, "", 0)?
    _one(h, "x", 1, "x\n", 1)?
    _one(h, "x\r\n", 1, "x\n", 1)?
    _one(h, "a\x00\xff\n", 1, "a\x00\xfe\n", 1)?
    let long = "longlong\n"
    let moves =
      DiffLines(long + "a\nb\n", "a\nb\n" + long) as Array[LineChange] val
    h.assert_eq[USize](2, moves.size())
    _range(h, moves(0)?.before, 0, 1, long)
    _range(h, moves(0)?.after, 0, 0, "")
    _range(h, moves(1)?.before, 3, 0, "")
    _range(h, moves(1)?.after, 2, 1, long)

  fun _numstat(h: TestHelper) ? =>
    let raw = String.from_array([255; 10])
    let early: String = "x".mul(7999) + "\x00"
    let late: String = "x" + early
    h.assert_true(DiffLines.numstat("", "") is None)
    h.assert_true(DiffLines.numstat(early, "x".mul(7999) + "\x00") is None)
    h.assert_true(DiffLines.numstat(early, raw) is BinaryDiff)
    h.assert_true(DiffLines.numstat(raw, early) is BinaryDiff)
    h.assert_true(DiffLines.numstat(early, late) is BinaryDiff)
    let text = DiffLines.numstat(late, raw + "y") as LineStats
    h.assert_eq[USize](2, text.insertions)
    h.assert_eq[USize](1, text.deletions)
    let added = DiffLines.numstat("", late) as LineStats
    h.assert_eq[USize](1, added.insertions)
    h.assert_eq[USize](0, added.deletions)
    let removed = DiffLines.numstat(raw, "") as LineStats
    h.assert_eq[USize](0, removed.insertions)
    h.assert_eq[USize](1, removed.deletions)

  fun _one(h: TestHelper, a: String, n: USize, b: String, m: USize) ? =>
    let changes = DiffLines(a, b) as Array[LineChange] val
    h.assert_eq[USize](1, changes.size())
    _range(h, changes(0)?.before, 0, n, a)
    _range(h, changes(0)?.after, 0, m, b)
    let counts = DiffLines.stats(a, b) as LineStats
    h.assert_eq[USize](m, counts.insertions)
    h.assert_eq[USize](n, counts.deletions)

  fun _range(h: TestHelper, r: LineRange, i: USize, n: USize, data: String) =>
    h.assert_eq[USize](i, r.offset)
    h.assert_eq[USize](n, r.count)
    h.assert_eq[String](data, r.bytes)

class \nodoc\ iso _TestLineLimits is UnitTest
  fun name(): String => "git/diff-lines/limits"

  fun apply(h: TestHelper) ? =>
    _boundary(h, 10, 100_000)?
    _boundary(h, 'x', 16_777_216)?
    for a in ["\n\n"; "\nx"; "aa"].values() do
      h.assert_eq[USize](0, _LineDiff(a, a, 2, 2)?()?.size())
      h.assert_eq[USize](1, _LineDiff(a, "", 2, 2)?()?.size())
      h.assert_eq[USize](1, _LineDiff("", a, 2, 2)?()?.size())
    end
    for b in ["\n\n\n"; "\n\nx"].values() do
      _over(h, b, 3, 2)
    end
    _over(h, "aaa", 2, 2)

    let a = "x\n"
    let b = "aaa\nx\nbbbb\n"
    for (left, right) in [(a, b); (b, a)].values() do
      let edits = _LineDiff(left, right where edits = 2, work = 2)?()?
      h.assert_eq[USize](2, edits.size())
      h.assert_error({()? => _LineDiff(left, right where work = 1)?()? })
    end
    h.assert_error({()? => _LineDiff(a, b + "c\n" where edits = 2)?()? })
    h.assert_error({()? => _LineDiff(a, "b\nc\n" where edits = 2)?()? })
    h.assert_eq[USize](1, _LineDiff(a, "b\n" where edits = 2)?()?.size())
    let extra = "p\n1\n2\n3\ns\n"
    let pair = "p\ns\n"
    h.assert_eq[USize](1, _LineDiff(pair, extra where edits = 2)?()?.size())
    h.assert_eq[USize](1, _LineDiff(extra, pair where edits = 2)?()?.size())
    _LineDiff(pair, pair where checks = 2, work = 4)?()?
    h.assert_error({()? => _LineDiff(pair, pair where checks = 1)?()? })
    h.assert_error({()? => _LineDiff(pair, pair where work = 3)?()? })
    h.assert_error({()? => _LineDiff("x", "yz" where checks = 0)?()? })
    h.assert_error({()? => _LineDiff("x\n", "y\n" where work = 1)?()? })
    let longer: String = b + "s\n"
    _LineDiff(a + "s\n", longer where work = 4)?()?
    h.assert_error({()? => _LineDiff(a + "s\n", longer where work = 3)?()? })

    let only = _LineDiff(pair, extra where edits = 2)?.stats()?
    h.assert_eq[USize](3, only.insertions)
    h.assert_eq[USize](0, only.deletions)
    let swap = _LineDiff("a\n", "b\n" where edits = 2)?.stats()?
    h.assert_eq[USize](1, swap.insertions)
    h.assert_eq[USize](1, swap.deletions)
    h.assert_error({()? => _LineDiff(a, "b\nc\n" where edits = 2)?.stats()? })
    h.assert_error({()? => _LineDiff(pair, pair where checks = 1)?.stats()? })
    h.assert_error({()? => _LineDiff(pair, pair where work = 3)?.stats()? })
    _LineDiff(pair, pair where checks = 2, work = 4)?.stats()?

  fun _boundary(h: TestHelper, byte: U8, limit: USize) ? =>
    let over =
      String.from_array(recover val Array[U8].init(byte, limit + 1) end)
    let exact = over.trim(0, limit)
    let changes = DiffLines(exact, "") as Array[LineChange] val
    h.assert_eq[USize](1, changes.size())
    h.assert_eq[USize](limit, changes(0)?.before.bytes.size())
    h.assert_true(DiffLines(over, "") is InvalidData)
    h.assert_true(DiffLines("", over) is InvalidData)
    h.assert_true(DiffLines.unified(over, "") is InvalidData)
    h.assert_true(DiffLines.unified("", over) is InvalidData)
    h.assert_true(DiffLines.unified(over, over) is InvalidData)
    let counts = DiffLines.stats(exact, "") as LineStats
    let expected: USize = if byte == 10 then 100_000 else 1 end
    let added = DiffLines.stats("", exact) as LineStats
    h.assert_eq[USize](expected, added.insertions)
    h.assert_eq[USize](0, added.deletions)
    h.assert_eq[USize](expected, counts.deletions)
    h.assert_eq[USize](0, counts.insertions)
    h.assert_true(DiffLines.stats(over, "") is InvalidData)
    h.assert_true(DiffLines.stats("", over) is InvalidData)
    h.assert_true(DiffLines.stats(over, over) is InvalidData)
    h.assert_true(DiffLines.numstat(exact, exact) is None)
    h.assert_true(DiffLines.numstat(exact, "\x00") is BinaryDiff)
    h.assert_true(DiffLines.numstat("\x00", exact) is BinaryDiff)
    h.assert_true(DiffLines.numstat("", over) is InvalidData)
    h.assert_true(DiffLines.numstat(over, "") is InvalidData)
    if byte == 10 then
      h.assert_true(DiffLines.numstat(over, over) is None)
      h.assert_true(DiffLines.numstat("\x00", over) is BinaryDiff)
    else
      h.assert_true(DiffLines.numstat(over, over) is InvalidData)
      h.assert_true(DiffLines.numstat(over, "\x00") is InvalidData)
      h.assert_true(DiffLines.numstat("\x00", over) is InvalidData)
    end

  fun _over(h: TestHelper, a: String, bytes: USize, lines: USize) =>
    h.assert_error({()? => _LineDiff(a, a, bytes, lines)?()? })
    h.assert_error({()? => _LineDiff(a, "", bytes, lines)?()? })
    h.assert_error({()? => _LineDiff("", a, bytes, lines)?()? })

class \nodoc\ iso _TestLineMinimum is UnitTest
  fun name(): String => "git/diff-lines/minimum"

  fun apply(h: TestHelper) ? =>
    // Drop the leading 1 bit to generate every string of up to five
    // tokens. Unequal widths distinguish byte offsets from line offsets.
    for i in Range[USize].till(1, 64) do
      let a = _tokens(i)
      for j in Range[USize].till(1, 64) do
        try _check(a, _tokens(j))?
        else
          h.fail("Token sequences " + i.string() + " and " + j.string())
          error
        end
      end
    end

  fun _tokens(bits: USize): Array[String] val =>
    var n = bits
    let tokens = recover iso Array[String] end
    while n > 1 do
      tokens.push(if (n and 1) == 0 then "a\n" else "bbb\n" end)
      n = n >> 1
    end
    consume tokens

  fun _check(a: Array[String] val, b: Array[String] val) ? =>
    let before: String = "".join(a.values())
    let after: String = "".join(b.values())
    let changes = DiffLines(before, after) as Array[LineChange] val
    var x: USize = 0
    var y: USize = 0
    var cost: USize = 0
    let replay = String
    for (i, change) in changes.pairs() do
      let left = change.before
      let right = change.after
      let keep = _gap(a, x, left)?
      if (i > 0) and (keep.size() == 0) then error end
      if keep != _gap(b, y, right)? then error end
      if (left.count == 0) and (right.count == 0) then error end
      replay .> append(keep) .> append(right.bytes)
      x = left.offset + left.count
      y = right.offset + right.count
      cost = cost + left.count + right.count
    end
    replay.append("".join(a.trim(x).values()))
    if replay != after then error end
    let kept = _lcs(a, b)?
    if cost != ((a.size() + b.size()) - (2 * kept)) then error end
    let counts = DiffLines.stats(before, after) as LineStats
    if counts.insertions != (b.size() - kept) then error end
    if counts.deletions != (a.size() - kept) then error end

  fun _gap(tokens: Array[String] val, start: USize, span: LineRange)
    : String ?
  =>
    if (span.offset < start) or (span.offset > tokens.size()) then error end
    if span.count > (tokens.size() - span.offset) then error end
    let lines = tokens.trim(span.offset, span.offset + span.count)
    if span.bytes != "".join(lines.values()) then error end
    "".join(tokens.trim(start, span.offset).values())

  fun _lcs(a: Array[String] val, b: Array[String] val): USize ? =>
    // Longest common subsequence lengths for each pair of prefixes.
    var row = Array[USize].init(0, b.size() + 1)
    for left in a.values() do
      let next = [as USize: 0]
      for (i, right) in b.pairs() do
        if left == right then next.push(row(i)? + 1)
        else next.push(row(i + 1)?.max(next(i)?))
        end
      end
      row = next
    end
    row(b.size())?

class \nodoc\ iso _TestUnified is UnitTest
  fun name(): String => "git/diff-lines/unified"

  fun apply(h: TestHelper) ? =>
    let missing = "\\ No newline at end of file\n"
    _check(h, "", "", "")?
    _check(h, "same", "same", "")?
    _check(h, "", "x\n", "@@ -0,0 +1 @@\n+x\n")?
    _check(h, "x\n", "", "@@ -1 +0,0 @@\n-x\n")?
    _check(h, "a\nc\n", "a\nb\nc\n", "@@ -1,0 +2 @@\n+b\n", 0)?
    _check(h, "a\nb\nc\n", "a\nc\n", "@@ -2 +1,0 @@\n-b\n", 0)?
    _check(h, "x\n", "x", "@@ -1 +1 @@\n-x\n+x\n" + missing)?
    let replaced: String = "@@ -1 +1 @@\n-x\n" + missing + "+y\n" + missing
    _check(h, "x", "y", replaced)?
    let tail: String = "@@ -1,2 +1,2 @@\n-x\n+y\n tail\n" + missing
    _check(h, "x\ntail", "y\ntail", tail)?
    let raw = String.from_array([255; 0; 13; 10])
    _check(h, "x\n", raw, "@@ -1 +1 @@\n-x\n+" + raw)?
    let gap = "1\n2\n3\n4\n5\n6\n"
    let old: String = "a\n" + gap + "b\n"
    let fresh: String = "x\ny\n" + gap + "z\n"
    let joined = "@@ -1,8 +1,9 @@\n-a\n+x\n+y\n 1\n 2\n 3\n 4\n 5\n 6\n-b\n+z\n"
    _check(h, old, fresh, joined)?
    let seven: String = gap + "7\n"
    let a: String = "a\n" + seven + "b\n"
    let b: String = "x\ny\n" + seven + "z\n"
    let separate: String =
      "@@ -1,4 +1,5 @@\n-a\n+x\n+y\n 1\n 2\n 3\n" +
      "@@ -6,4 +7,4 @@\n 5\n 6\n 7\n-b\n+z\n"
    _check(h, a, b, separate)?
    let all =
      "@@ -1,9 +1,10 @@\n-a\n+x\n+y\n 1\n 2\n 3\n 4\n 5\n 6\n 7\n-b\n+z\n"
    _check(h, a, b, all, USize.max_value())?
    _check(h, a, b, all, (USize.max_value() / 2) + 1)?
    let apart = "@@ -1 +1 @@\n-a\n+b\n@@ -3 +3 @@\n-c\n+d\n"
    _check(h, "a\nx\nc\n", "b\nx\nd\n", apart, 0)?

  fun _check(
    h: TestHelper,
    a: String,
    b: String,
    expected: String,
    context: USize = 3)
    ?
  =>
    h.assert_eq[String](expected, DiffLines.unified(a, b, context) as String)
    h.assert_eq[String](b, ApplyHunks(a, expected) as String)
