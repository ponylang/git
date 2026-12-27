use "collections"
use "files"
use "pony_test"

primitive \nodoc\ _RenameFixture
  fun entry(obj: GitObject, mode: String = "100644"): Entry ? =>
    Entry("x", obj.id, mode)?

  fun body(n: USize): GitObject ? =>
    GitObject.from_body(BlobKind, "a\n".mul(n) + "b\n".mul(100 - n))?

  fun repo(items: Array[GitObject]): Repository ? =>
    OpenRepository.from_objects(items) as Repository

  fun del(path: String, obj: GitObject): TreeChange ? =>
    TreeChange._create(path, entry(obj)?, None)

  fun add(path: String, obj: GitObject): TreeChange ? =>
    TreeChange._create(path, None, entry(obj)?)

  fun rows(items: Array[GitObject], changes: Array[TreeChange])
    : Array[RenameChange] val ?
  =>
    repo(items)?.detect_renames(changes) as Array[RenameChange] val

class \nodoc\ iso _TestDetectRenames is UnitTest
  fun name(): String => "git/detect-renames"

  fun apply(h: TestHelper) ? =>
    let f = _RenameFixture
    let a = f.body(100)?
    let b = f.body(99)?
    let c = f.body(90)?
    let tiny = GitObject.from_body(BlobKind, "a\n")?
    for n in [as USize: 49; 50; 51; 74; 75; 76].values() do
      let obj = f.body(n)?
      let from = f.del("s/x", a)?
      let dest = TreeChange._create("t/x", None, f.entry(obj, "100755")?)
      let alt = f.add("t/y", b)?
      let rows = f.rows([a; obj], [from; dest])?
      if n < 50 then
        h.assert_eq[USize](2, rows.size())
        h.assert_is[TreeChange](from, rows(0)? as TreeChange)
        h.assert_is[TreeChange](dest, rows(1)? as TreeChange)
      else
        h.assert_eq[USize](1, rows.size())
        let move = rows(0)? as EditedRename
        h.assert_is[TreeChange](from, move.deletion)
        h.assert_is[TreeChange](dest, move.addition)
        h.assert_eq[U16]((n * 600).u16(), move.score.points)
      end
      let picks = f.rows([a; obj; b], [from; dest; alt])?
      let pos: USize = if n >= 75 then 0 else 1 end
      let selected = picks(pos)? as EditedRename
      h.assert_is[TreeChange](
        if n >= 75 then dest else alt end,
        selected.addition)
    end

    let from = f.del("s/x", a)?
    let dest = f.add("t/x", c)?
    let alt = f.add("t/y", b)?
    let extra = f.add("u/x", tiny)?
    let other = f.del("a/x", tiny)?
    let objs: Array[GitObject] = [a; b; c; tiny]
    let x = f.rows(objs, [other; from; dest; alt])?
    h.assert_is[TreeChange](alt, (x(2)? as EditedRename).addition)
    let y = f.rows(objs, [from; dest; alt; extra])?
    h.assert_is[TreeChange](alt, (y(1)? as EditedRename).addition)
    let z = f.rows(objs, [other; from; dest; alt; extra])?
    h.assert_is[TreeChange](dest, (z(0)? as EditedRename).addition)
    h.assert_is[TreeChange](alt, z(1)? as TreeChange)
    h.assert_is[TreeChange](other, (z(2)? as ExactRename).deletion)

    let second = f.body(75)?
    let fallback = f.del("s/z", second)?
    let earlier = f.add("t/a", c)?
    let both = f.rows([a; b; c; second], [from; fallback; earlier; alt])?
    h.assert_is[TreeChange](fallback, (both(0)? as EditedRename).deletion)
    h.assert_is[TreeChange](from, (both(1)? as EditedRename).deletion)
    _slots(h, a, b, tiny)?
    _partition(h, a, b)?
    _precision(h)?

  fun _precision(h: TestHelper) ? =>
    let f = _RenameFixture
    let src = GitObject.from_body(BlobKind, "a\n".mul(1000))?
    let weak = GitObject.from_body(BlobKind, "a\n".mul(700) + "b\n".mul(300))?
    let best = GitObject.from_body(BlobKind, "a\n".mul(701) + "b\n".mul(299))?
    let tie = GitObject.from_body(BlobKind, "a\n".mul(700) + "c\n".mul(300))?
    let first = f.add("t/a", best)?
    let named = f.add("t/x", weak)?
    let from = f.del("s/x", src)?
    let high = f.rows([src; weak; best], [from; first; named])?
    let move = high(0)? as EditedRename
    h.assert_is[TreeChange](first, move.addition)
    h.assert_eq[U16](42_060, move.score.points)
    let same = f.rows([src; weak; tie], [from; f.add("t/a", tie)?; named])?
    h.assert_is[TreeChange](named, (same(1)? as EditedRename).addition)

  fun _slots(h: TestHelper, a: GitObject, b: GitObject, tiny: GitObject) ? =>
    let f = _RenameFixture
    let changes = Array[TreeChange]
    for i in Range[USize].till(0, 5) do
      changes.push(f.del("s/" + i.string(), b)?)
    end
    let sources: Array[TreeChange] = changes.clone()
    for i in Range[USize].till(0, 5) do
      changes.push(f.add("t/z" + i.string(), a)?)
    end
    let slots = f.rows([a; b], changes)?
    h.assert_eq[USize](6, slots.size())
    h.assert_is[TreeChange](changes(4)?, slots(0)? as TreeChange)
    for i in Range[USize].till(0, 4) do
      let pair = slots(i + 1)? as EditedRename
      h.assert_is[TreeChange](changes(i)?, pair.deletion)
      h.assert_is[TreeChange](changes(i + 5)?, pair.addition)
      changes(i + 5)? = f.add("t/" + i.string(), a)?
    end
    h.assert_is[TreeChange](changes(9)?, slots(5)? as TreeChange)
    let reserved = f.rows([a; b], changes)?
    h.assert_eq[USize](5, reserved.size())
    h.assert_is[TreeChange](
      changes(4)?,
      (reserved(4)? as EditedRename).deletion)
    sources.push(changes(9)?)
    for weak in [tiny; f.body(0)?; f.body(40)?; f.body(85)?].values() do
      sources(0)? = f.del("s/0", weak)?
      let rows = f.rows([a; b; weak], sources)?
      h.assert_is[TreeChange](sources(4)?, (rows(4)? as EditedRename).deletion)
    end

    let mid = f.body(85)?
    let low = f.body(40)?
    for i in Range[USize].till(0, 4) do
      sources(i)? = f.del("s/" + i.string(), if i == 2 then low else mid end)?
    end
    sources(1)? = f.del("s/1", b)?
    let later = f.rows([a; b; low; mid], sources)?
    h.assert_is[TreeChange](sources(1)?, (later(4)? as EditedRename).deletion)
    let tied = f.body(70)?
    for i in Range[USize].till(0, 5) do
      sources(i)? = f.del("s/" + i.string(), tied)?
    end
    sources(5)? = f.add("t/4", a)?
    let named = f.rows([a; tied], sources)?
    h.assert_is[TreeChange](sources(4)?, (named(4)? as EditedRename).deletion)

  fun _partition(h: TestHelper, a: GitObject, b: GitObject) ? =>
    let f = _RenameFixture
    let file = f.entry(a)?
    let fresh = f.entry(b, "100755")?
    let pool: Array[Entry] =
      [ file; fresh; f.entry(a, "120000")?; f.entry(b, "160000")?
        Entry._create("x", "100644", _Hex.decode(_Names.zero())?) ]
    for left in pool.values() do
      for right in pool.values() do
        let input: Array[TreeChange] =
          [ TreeChange._create("a", None, right)
            TreeChange._create("b", left, None)
            TreeChange._create("c", file, fresh)
            TreeChange._create("d", file, None)
            TreeChange._create(String.from_array([255]), None, fresh) ]
        let saved: Array[TreeChange] val = input.clone()
        let rows = f.rows([a; b], input)?
        let exact = ExactRenames.prefer_basename(input)
        let expected = MapIs[TreeChange, TreeChange]
        for pair in (exact as Array[(TreeChange | ExactRename)] val).values() do
          match pair
          | let move: ExactRename => expected(move.addition) = move.deletion
          end
        end
        let seen = SetIs[TreeChange]
        var previous = ""
        for row in rows.values() do
          let item =
            match \exhaustive\ row
            | let move: ExactRename =>
              let old = expected.remove(move.addition)?._2
              h.assert_is[TreeChange](old, move.deletion)
              h.assert_false(seen.contains(move.deletion))
              seen.set(move.deletion)
              move.addition
            | let edit: EditedRename =>
              h.assert_true(edit.deletion.after is None)
              h.assert_true(edit.addition.before is None)
              let src = edit.deletion.before as Entry
              let dst = edit.addition.after as Entry
              h.assert_true(src.mode.at("100") and dst.mode.at("100"))
              h.assert_true(src.id.hex != _Names.zero())
              h.assert_true(dst.id.hex != _Names.zero())
              h.assert_true(src.id != dst.id)
              h.assert_false(seen.contains(edit.deletion))
              seen.set(edit.deletion)
              h.assert_eq[U16](59_400, edit.score.points)
              edit.addition
            | let change: TreeChange => change
            end
          h.assert_true(item.path > previous)
          previous = item.path
          h.assert_false(seen.contains(item))
          seen.set(item)
        end
        h.assert_eq[USize](0, expected.size())
        h.assert_eq[USize](saved.size(), seen.size())
        for (i, change) in saved.pairs() do
          h.assert_is[TreeChange](change, input(i)?)
          h.assert_true(seen.contains(change))
        end
      end
    end

class \nodoc\ iso _TestRenameAccess is UnitTest
  fun name(): String => "git/detect-renames/access"

  fun apply(h: TestHelper) ? =>
    let f = _RenameFixture
    let a = f.body(100)?
    let b = f.body(99)?
    let absent = f.body(30)?
    let old = f.del("a", absent)?
    let fresh = f.add("z", absent)?
    let left = f.del("b", a)?
    let right = f.add("c", b)?
    let auth = FileAuth(h.env.root)
    let invalid = FilePath(auth, "bad\x00path")
    let empty = f.repo([])?
    let exact: Array[TreeChange] = [old; fresh]
    let result = OpenRepository.detect_renames(invalid, exact)
    let pair = (result as Array[RenameChange] val)(0)? as ExactRename
    h.assert_is[TreeChange](old, pair.deletion)
    let single = empty.detect_renames([right]) as Array[RenameChange] val
    h.assert_eq[USize](1, single.size())
    h.assert_true(empty.detect_renames([right; left]) is InvalidRequest)
    h.assert_true(
      OpenRepository.detect_renames(invalid, [old; old]) is InvalidRequest)
    h.assert_true(empty.detect_renames([left; right]) is MissingObject)
    let wrong = GitObject.from_body(TreeKind, "")?
    let repo = f.repo([wrong; a; b])?
    let malformed = f.add("d", wrong)?
    h.assert_true(repo.detect_renames([left; right; malformed]) is InvalidData)
    h.assert_true(repo.detect_renames([left; right; fresh]) is MissingObject)
    let rights = recover val FileCaps .> all() .> unset(FileSeek) end
    let dir = FilePath(auth, ".", rights)
    h.assert_true(
      OpenRepository.detect_renames(dir, [left; right]) is ReadFailed)

    let changes: Array[TreeChange] = [old; left]
    for i in Range[USize].till(0, 4096) do
      changes.push(f.add("d" + (10000 + i).string(), b)?)
    end
    changes.push(fresh)
    let single_side: Array[TreeChange] = changes.slice(2)
    single_side.push(f.add("zz", b)?)
    let kept = empty.detect_renames(single_side) as Array[RenameChange] val
    h.assert_eq[USize](4098, kept.size())
    h.assert_true(empty.detect_renames(changes) is MissingObject)
    h.assert_true(OpenRepository.detect_renames(dir, changes) is ReadFailed)
    changes.push(f.add("zz", b)?)
    h.assert_true(empty.detect_renames(changes) is InvalidRequest)
    h.assert_true(OpenRepository.detect_renames(dir, changes) is InvalidRequest)
    _limits(h)?

  fun _limits(h: TestHelper) ? =>
    let a = _Object(3, "a\nb\n")?
    let b = _Object(3, "a\nc\n")?
    let c = _Object(3, "x")?
    let store: _Objects =
      recover val Map[String, _Object] .> insert(a.id, a) .> insert(b.id, b)
        .> insert(c.id, c)
      end
    let first = Entry._create("x", "100644", a.id)
    let next = Entry._create("x", "100644", b.id)
    let tiny = Entry._create("x", "100644", c.id)
    let changes: Array[TreeChange] =
      [ TreeChange._create("a", first, None)
        TreeChange._create("b", None, next)
        TreeChange._create("c", None, next)
        TreeChange._create("d", None, tiny) ]
    let result = _DetectRenames(changes, store, 4, 9, 16)
    h.assert_eq[USize](3, (result as Array[RenameChange] val).size())
    h.assert_true(_DetectRenames(changes, store, 3, 9, 16) is InvalidData)
    h.assert_true(_DetectRenames(changes, store, 4, 8, 16) is InvalidData)
    h.assert_true(_DetectRenames(changes, store, 4, 9, 15) is InvalidData)

class \nodoc\ iso _TestRenameScores is UnitTest
  fun name(): String => "git/detect-renames/scores"

  fun apply(h: TestHelper) ? =>
    let f = _RenameFixture
    let reuse = _SpanCounts.reusable()
    let pool: Array[String] =
      ["a\nb\n"; "a\nc\n"; "c\nc\n"; "b\nb\n"; "a\r\n"; "\x00\n"; "a\n"]
    for a in pool.values() do
      for b in pool.values() do
        let expected = BlobSimilarity(a, b) as SimilarityScore
        let actual = BlobSimilarity._score(a, b, reuse) as SimilarityScore
        h.assert_eq[U16](expected.points, actual.points)
      end
    end
    let first = GitObject.from_body(BlobKind, "a\n")?
    for body in ["a\nb\n"; "a\nb\nx"].values() do
      let other = GitObject.from_body(BlobKind, body)?
      for (a, b) in [(first, other); (other, first)].values() do
        let rows = f.rows([a; b], [f.del("a", a)?; f.add("b", b)?])?
        if body.size() == 4 then
          h.assert_eq[U16](30_000, (rows(0)? as EditedRename).score.points)
        else
          h.assert_eq[USize](2, rows.size())
        end
      end
    end
    let old = GitObject.from_body(BlobKind, "a\nb\n")?
    let fresh = GitObject.from_body(BlobKind, "b\na\n")?
    let rows = f.rows([old; fresh], [f.add("a", fresh)?; f.del("b", old)?])?
    h.assert_eq[U16](60_000, (rows(0)? as EditedRename).score.points)
