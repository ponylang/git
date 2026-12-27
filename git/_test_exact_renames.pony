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
    h.assert_true(ExactRenames([first; last; edit]) is InvalidRequest)
    h.assert_true(ExactRenames([first; edit; edit]) is InvalidRequest)
    h.assert_true(ExactRenames([last; last]) is InvalidRequest)
    h.assert_true(ExactRenames([edit; first]) is InvalidRequest)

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
    let rows = ExactRenames(input) as Array[(TreeChange | ExactRename)] val
    h.assert_eq[USize](saved.size(), input.size())
    var pos: USize = 0
    for (i, change) in saved.pairs() do
      h.assert_is[TreeChange](change, input(i)?)
      let peer = _peer(change, saved)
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

  fun _peer(change: TreeChange, all: Array[TreeChange] val)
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
    var match': (TreeChange | None) = None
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
      if match' isnt None then return end
      if (candidate.after is None) == (change.after is None) then return end
      match' = candidate
    end
    match'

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
      changes.push(TreeChange._create("z", None, file))
      h.assert_true(ExactRenames(changes) is InvalidRequest)
    end
