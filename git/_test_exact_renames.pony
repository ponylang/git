use "collections"
use "pony_test"

class \nodoc\ iso _TestExactRenames is UnitTest
  fun name(): String => "git/exact-renames"

  fun apply(h: TestHelper) ? =>
    let prefix: String = "1".mul(39)
    let a = _Hex.decode(prefix + "0")?
    let b = _Hex.decode(prefix + "1")?
    let zero = _Hex.decode(_Names.zero())?
    let file = Entry._create("x", "100644", a)
    let exec = Entry._create("x", "100755", a)
    let link = Entry._create("x", "120000", a)
    let sub = Entry._create("x", "160000", a)
    let other = Entry._create("x", "100644", b)
    let bad = Entry._create("x", "100644", zero)

    _check(h, [], [])?
    _check(h, [bad; None], [None; bad])?
    _check(h, [file; exec; None], [None; None; other])?
    _check(h, [None; None; other], [file; exec; None])?
    _check(h, [file; exec; None], [None; None; file])?
    _check(h, [file; None; None], [None; file; exec])?
    _check(
      h,
      [file; exec; link; None; None; sub; None; None],
      [None; None; None; file; exec; None; link; sub])?
    _check(h, [file; None; exec; other; None], [None; other; file; None; exec])?
    _check(h, [file; exec; file; None], [None; None; None; other])?
    _check(h, [None; None; None; other], [file; exec; file; None])?
    let pool: Array[(Entry | None)] = [file; exec; link; sub; other; bad]
    for i in Range[USize].till(0, pool.size()) do
      for j in Range[USize].till(0, pool.size()) do
        for k in Range[USize].till(0, pool.size()) do
          _check(
            h,
            [pool(i)?; None; file; None; pool(j)?],
            [None; pool(k)?; other; pool(i)?; None])?
        end
      end
    end

    let first = TreeChange._create("a", file, None)
    let last = TreeChange._create(String.from_array([255]), None, exec)
    let edit = TreeChange._create("z", file, exec)
    _invalid(h, [first; last; edit])
    _invalid(h, [first; edit; edit])
    _invalid(h, [last; last])
    _invalid(h, [edit; first])

  fun _invalid(h: TestHelper, input: Array[TreeChange]) =>
    h.assert_true(ExactRenames(input) is InvalidRequest)
    h.assert_true(ExactRenames.prefer_basename(input) is InvalidRequest)

  fun _check(
    h: TestHelper,
    old: Array[(Entry | None)],
    fresh: Array[(Entry | None)])
    ?
  =>
    let input = Array[TreeChange]
    for i in Range[USize].till(0, old.size()) do
      let path: String =
        if (i + 1) == old.size() then String.from_array([255])
        else i.string()
        end
      input.push(TreeChange._create(path, old(i)?, fresh(i)?))
    end
    let saved: Array[TreeChange] val = input.clone()
    _verify(h, input, saved, false)?
    _verify(h, input, saved, true)?

  fun _verify(
    h: TestHelper,
    input: Array[TreeChange],
    saved: Array[TreeChange] val,
    prefer: Bool)
    ?
  =>
    let result =
      if prefer then ExactRenames.prefer_basename(input)
      else ExactRenames(input)
      end
    let rows = result as Array[(TreeChange | ExactRename)] val
    h.assert_eq[USize](saved.size(), input.size())
    var pos: USize = 0
    for (i, change) in saved.pairs() do
      h.assert_is[TreeChange](change, input(i)?)
      let peer = _peer(change, saved, prefer)
      match peer
      | let partner: TreeChange =>
        if change.after is None then continue end
        let move = rows(pos)? as ExactRename
        h.assert_is[TreeChange](change, move.addition)
        h.assert_is[TreeChange](partner, move.deletion)
      else
        h.assert_is[TreeChange](change, rows(pos)? as TreeChange)
      end
      pos = pos + 1
    end
    h.assert_eq[USize](pos, rows.size())

  fun _peer(change: TreeChange, all: Array[TreeChange] val, prefer: Bool)
    : (TreeChange | None)
  =>
    if (change.before isnt None) and (change.after isnt None) then return end
    let entry =
      match change.before
      | let old: Entry => old
      else
        match change.after
        | let fresh: Entry => fresh
        else return
        end
      end
    if entry.id.hex == _Names.zero() then return end
    // These paths have distinct basenames. The nth deletion pairs
    // with the nth addition when the caller accepts ambiguous moves.
    var rank: USize = 0
    let opposite = Array[TreeChange]
    for candidate in all.values() do
      if candidate is change then continue end
      let item =
        match (candidate.before, candidate.after)
        | (None, let added: Entry) => added
        | (let removed: Entry, None) => removed
        else continue
        end
      if item.id != entry.id then continue end
      if (entry.mode != item.mode) and
        not (item.mode.at("100") and entry.mode.at("100"))
      then
        continue
      end
      if (candidate.after is None) == (change.after is None) then
        if not prefer then return end
        if candidate.path < change.path then rank = rank + 1 end
      else
        opposite.push(candidate)
      end
    end
    if not prefer and (opposite.size() != 1) then return end
    try opposite(rank)? end

class \nodoc\ iso _TestRenameLimits is UnitTest
  fun name(): String => "git/exact-renames/limits"

  fun apply(h: TestHelper) ? =>
    let file = Entry("x", ObjectId.from_body(BlobKind, "x")?, "100644")?
    let padding: String = "p".mul(4096)
    for count in [as USize: 200_000; 8192].values() do
      let changes = Array[TreeChange](count + 1)
      for i in Range[USize].till(0, count) do
        let number = (100_000 + i).string()
        let path: String =
          if count == 8192 then number + padding.trim(number.size())
          else number
          end
        changes.push(TreeChange._create(path, None, file))
      end
      let rows = ExactRenames(changes) as Array[(TreeChange | ExactRename)] val
      h.assert_eq[USize](count, rows.size())
      let more = ExactRenames.prefer_basename(changes)
      h.assert_eq[USize](
        count, (more as Array[(TreeChange | ExactRename)] val).size())
      changes.push(TreeChange._create("z", None, file))
      h.assert_true(ExactRenames.prefer_basename(changes) is InvalidRequest)
      h.assert_true(ExactRenames(changes) is InvalidRequest)
    end

class \nodoc\ iso _TestRenamePreference is UnitTest
  fun name(): String => "git/exact-renames/preference"

  fun apply(h: TestHelper) ? =>
    _check(
      h,
      ["a/X"; "b/deep/x"; "c/x"],
      ["x"; "y/x"; "z/q"; "zz/x"],
      [1; 2; 0])?
    let raw: String = String.from_array([255])
    _check(h, ["a/" + String.from_array([254]); "b/" + raw], [raw], [1])?
    _check(h, ["a/x"; "b/y"], ["c/z"; "d/x"], [0; 1])?
    _check(h, ["c/z"; "d/x"], ["a/x"; "b/y"], [1; 0])?
    let paths = Array[String]
    for i in Range[USize].till(0, 101) do
      paths.push("s/" + (1000 + i).string().trim(1))
    end
    _check(h, paths, ["t/099"], [99])?
    _check(h, paths, ["t/100"], [0])?
    _check(h, paths, ["t/050"; "u/100"; "v/miss"; "w/miss"], [50; 100; 0; 1])?
    _check(h, paths, ["t/miss"; "u/100"; "v/miss"], [0; 100; 1])?

  fun _check(
    h: TestHelper,
    old: Array[String],
    fresh: Array[String],
    picks: Array[USize])
    ?
  =>
    let file = Entry("entry", ObjectId.from_body(BlobKind, "x")?, "100644")?
    let input = Array[TreeChange]
    let sources = Array[TreeChange]
    for path in old.values() do
      let change = TreeChange._create(path, file, None)
      sources.push(change)
    end
    if old(0)? < fresh(0)? then input.append(sources) end
    for path in fresh.values() do
      input.push(TreeChange._create(path, None, file))
    end
    if old(0)? > fresh(0)? then input.append(sources) end
    let saved: Array[TreeChange] val = input.clone()
    let plain = ExactRenames(input) as Array[(TreeChange | ExactRename)] val
    let result = ExactRenames.prefer_basename(input)
    let rows = result as Array[(TreeChange | ExactRename)] val
    h.assert_eq[USize](saved.size(), plain.size())
    h.assert_eq[USize](saved.size(), input.size())
    var target: USize = 0
    var source: USize = 0
    var pos: USize = 0
    for (i, change) in saved.pairs() do
      h.assert_is[TreeChange](change, input(i)?)
      h.assert_is[TreeChange](change, plain(i)? as TreeChange)
      if change.after is None then
        source = source + 1
        if picks.contains(source - 1) then continue end
      elseif target < picks.size() then
        let pair = rows(pos)? as ExactRename
        h.assert_is[TreeChange](sources(picks(target)?)?, pair.deletion)
        h.assert_is[TreeChange](change, pair.addition)
        target = target + 1
        pos = pos + 1
        continue
      end
      h.assert_is[TreeChange](change, rows(pos)? as TreeChange)
      pos = pos + 1
    end
    h.assert_eq[USize](picks.size(), target)
    h.assert_eq[USize](pos, rows.size())
