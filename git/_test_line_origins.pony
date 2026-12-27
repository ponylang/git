use "collections"
use "files"
use "pony_test"

class \nodoc\ _OriginFixture
  embed objects: Map[String, _Object] = Map[String, _Object]

  fun ref add(obj: _Object): ObjectId =>
    objects(obj.id) = obj
    ObjectId._create(obj.id)

  fun ref commit(
    body: String,
    parents: Array[_Object] box,
    mode: String = "100644")
    : _Object ?
  =>
    let blob = _Object(3, body)?
    add(blob)
    tree(_Object(2, mode + " x\x00" + blob.id)?, parents)?

  fun ref tree(root: _Object, parents: Array[_Object] box): _Object ? =>
    let item = _Fixture.commit(root, parents, "change")?
    add(root)
    add(item)
    item

  fun store(): _Objects =>
    let out = recover iso Map[String, _Object] end
    for (k, v) in objects.pairs() do out(k) = v end
    consume out

  fun repo(): Repository =>
    Repository._create(recover val Map[String, ObjectId] end, store())

class \nodoc\ iso _TestLineOrigins is UnitTest
  fun name(): String => "git/line-origins"

  fun apply(h: TestHelper) ? =>
    let f: _OriginFixture = _OriginFixture
    let root = f.commit("A\nB\nC\nD\n", [])?
    let edit = f.commit("X\nA\nC\nY\nD\n", [root])?
    let mode = f.commit("X\nA\nC\nY\nD\n", [edit], "100755")?
    let side = f.commit("X\nC\nZ\nD\n", [root])?
    let merge = f.commit("X\nC\nZ\nD\n", [mode; side])?
    f.objects.remove(side.id)?
    let id = ObjectId._create(merge.id)
    let marker = f.add(_Object(4, "object " + id.hex + "\ntype commit\n")?)
    let refname = "refs/tags/start"
    let refs = recover val Map[String, ObjectId] .> update(refname, marker) end
    let repo = Repository._create(refs, f.store())
    let snap = repo.snapshot(refname) as Snapshot
    let first = repo.line_origins(refname, "x", 1000) as LineOrigins
    h.assert_true(first.tip == id)
    h.assert_eq[USize](1, first.edges)
    _check(h, first, [None; None; merge; None])?
    let next = first.next as OriginCursor
    let short = f.repo().resume_line_origins(next, 1) as LineOrigins
    h.assert_true(short.tip == id)
    h.assert_eq[USize](1, short.edges)
    h.assert_is[Array[(ObjectId | None)] val](first.lines, short.lines)
    let final = snap.resume_line_origins(short.next as OriginCursor, 1)
      as LineOrigins
    _check(h, final, [edit; root; merge; root])?
    h.assert_eq[USize](1, final.edges)
    let both = repo.resume_line_origins(next, 2) as LineOrigins
    _check(h, both, [edit; root; merge; root])?
    h.assert_eq[USize](2, both.edges)
    h.assert_true(both.tip == id)
    let start = snap.line_origins("x", 1) as LineOrigins
    _check(h, start, [None; None; merge; None])?
    h.assert_true(repo.line_origins(marker, "x", 1) is Unsupported)
    h.assert_true(repo.line_origins("HEAD", "x", 1) is MissingRef)
    h.assert_true(repo.line_origins(id, "y", 1) is MissingPath)
    h.assert_true(snap.line_origins("x/y", 1) is MissingPath)
    for path in [""; "/x"; "x/"; "../x"].values() do
      h.assert_true(repo.line_origins(id, path, 1) is InvalidRequest)
      h.assert_true(snap.line_origins(path, 1) is InvalidRequest)
    end
    let caps = recover val FileCaps .> all() .> unset(FileSeek) end
    let dir = FilePath(FileAuth(h.env.root), ".", caps)
    h.assert_true(OpenRepository.line_origins(dir, id, "x", 1) is ReadFailed)
    let denied = OpenRepository.resume_line_origins(dir, next, 1)
    h.assert_true(denied is ReadFailed)
    for n in [as USize: 0; 1001].values() do
      h.assert_true(repo.line_origins(id, "x", n) is InvalidRequest)
      h.assert_true(repo.resume_line_origins(next, n) is InvalidRequest)
      h.assert_true(snap.line_origins("x", n) is InvalidRequest)
      h.assert_true(snap.resume_line_origins(next, n) is InvalidRequest)
      let initial = OpenRepository.line_origins(dir, id, "x", n)
      let more = OpenRepository.resume_line_origins(dir, next, n)
      h.assert_true(initial is InvalidRequest)
      h.assert_true(more is InvalidRequest)
    end
    let parts = _Path.parts("x")?
    let bytes = 2 * (("100644 x\x00".size()) + 20)
    let good = _LineWalk(f.store(), bytes, 2, 3).start(id, false, parts, 1)
    _check(h, good as LineOrigins, [None; None; merge; None])?
    let limits: Array[(USize, USize, USize)] =
      [(bytes - 1, 2, 3); (bytes, 1, 3); (bytes, 2, 2)]
    for (size, entries, links) in limits.values() do
      let walk = _LineWalk(f.store(), size, entries, links)
      h.assert_true(walk.start(id, false, parts, 1) is InvalidData)
    end
    _boundaries(h)?
    _sparse(h)?
    _indexed(h)?

  fun _indexed(h: TestHelper) ? =>
    let dir = FilePath.mkdtemp(FileAuth(h.env.root), "tmp.git.")?
    try
      let f: _OriginFixture = _OriginFixture
      let root = f.commit("A\n", [])?
      let mid = f.commit("A\nB\n", [root])?
      let tip = f.commit("A\nB\nC\n", [mid])?
      let id = ObjectId._create(tip.id)
      let marker = f.add(_Object(4, "object " + id.hex + "\ntype commit\n")?)
      let objects = recover iso Array[_Object] end
      for obj in f.objects.values() do objects.push(obj) end
      let pack = _WritePack(consume objects)?
      let index = IndexPack(pack) as PackIndex
      let base = "objects/pack/" + index.basename
      h.assert_true(dir.join("objects/pack")?.mkdir())
      h.assert_true(dir.join("refs/tags")?.mkdir())
      let refname = "refs/tags/start"
      _IndexFixture.write(dir, base + ".pack", pack)?
      _IndexFixture.write(dir, base + ".idx", index.bytes)?
      _IndexFixture.write(dir, "HEAD", id.hex + "\n")?
      _IndexFixture.write(dir, refname, marker.hex + "\n")?
      let raw = OpenRepository.line_origins(dir, marker, "x", 1)
      h.assert_true(raw is Unsupported)
      let first = OpenRepository.line_origins(dir, refname, "x", 1)
        as LineOrigins
      _check(h, first, [None; None; tip])?
      let cursor = first.next as OriginCursor
      let snap = OpenRepository.at_id(dir, id.hex) as Snapshot
      h.assert_true(snap.line_origins("x", 1) is MissingObject)
      _IndexFixture.write(dir, refname, _Hex(root.id) + "\n")?
      let last = OpenRepository.resume_line_origins(dir, cursor, 1)
        as LineOrigins
      h.assert_true(last.tip == id)
      _check(h, last, [root; mid; tip])?
    else
      error
    then
      h.assert_true(dir.remove())
    end

  fun _check(
    h: TestHelper,
    page: LineOrigins,
    expected: Array[(_Object | None)])
    ?
  =>
    var unknown = false
    h.assert_eq[USize](expected.size(), page.lines.size())
    for (i, value) in expected.pairs() do
      match value
      | let obj: _Object =>
        h.assert_eq[String](_Hex(obj.id), (page.lines(i)? as ObjectId).hex)
      else
        unknown = true
        h.assert_true(page.lines(i)? is None)
      end
    end
    h.assert_eq[Bool](unknown, page.next isnt None)

  fun _boundaries(h: TestHelper) ? =>
    let f: _OriginFixture = _OriginFixture
    let raw = f.commit("a\r\nb\x00\n\nc", [])?
    let fresh = f.commit("a\nb\x00\n\nc\n", [raw])?
    let start = ObjectId._create(fresh.id)
    let page = f.repo().line_origins(start, "x", 1) as LineOrigins
    _check(h, page, [fresh; raw; raw; fresh])?
    let ordered = f.commit("a\nb\n", [])?
    let reversed = f.commit("b\na\n", [ordered])?
    let pin = ObjectId._create(reversed.id)
    let moved = f.repo().line_origins(pin, "x", 1) as LineOrigins
    let a = moved.lines(0)? as ObjectId
    let b = moved.lines(1)? as ObjectId
    let old = ObjectId._create(ordered.id)
    h.assert_true(((a == old) and (b == pin)) or ((a == pin) and (b == old)))
    let lone = f.commit("a\n", [])?
    let twice = f.commit("a\na\n", [lone])?
    let duplicate = ObjectId._create(twice.id)
    let pair = f.repo().line_origins(duplicate, "x", 1) as LineOrigins
    h.assert_eq[USize](2, pair.lines.size())
    h.assert_true((pair.lines(0)? as ObjectId) != (pair.lines(1)? as ObjectId))
    let missing = _Object(1, "unavailable")?
    let empty = f.commit("", [missing])?
    let none = f.repo().line_origins(ObjectId._create(empty.id), "x", 1)
      as LineOrigins
    h.assert_eq[USize](0, none.edges)
    _check(h, none, [])?
    for mode in ["120000"; "160000"; "40000"].values() do
      let parent = f.tree(_Object(2, mode + " x\x00" + missing.id)?, [missing])?
      let child = f.commit("a", [parent])?
      let repo = f.repo()
      let invalid = repo.line_origins(ObjectId._create(parent.id), "x", 1)
      h.assert_true(invalid is InvalidRequest)
      let placed = repo.line_origins(ObjectId._create(child.id), "x", 1000)
      _check(h, placed as LineOrigins, [child])?
    end
    let blocked = f.commit("file", [missing])?
    let leaf = _Object(3, "inside")?
    f.add(leaf)
    let nested = _Object(2, "100644 y\x00" + leaf.id)?
    f.add(nested)
    let top = f.tree(_Object(2, "40000 x\x00" + nested.id)?, [blocked])?
    let single = f.repo().line_origins(ObjectId._create(top.id), "x/y", 2)
    _check(h, single as LineOrigins, [top])?
    let absent = f.tree(_Object(2, "")?, [missing])?
    let added = f.commit("a", [absent])?
    let result = f.repo().line_origins(ObjectId._create(added.id), "x", 5)
    _check(h, result as LineOrigins, [added])?

  fun _sparse(h: TestHelper) ? =>
    let f: _OriginFixture = _OriginFixture
    let absent = _Object(1, "missing")?
    let oldest = f.commit("B\n", [absent])?
    let middle = f.commit("A\nB\n", [oldest])?
    let tip = f.commit("A\n", [middle])?
    let id = ObjectId._create(tip.id)
    let repo = f.repo()
    let page = repo.line_origins(id, "x", 1000) as LineOrigins
    _check(h, page, [None])?
    let next = page.next as OriginCursor
    let ended = repo.resume_line_origins(next, 1000) as LineOrigins
    _check(h, ended, [middle])?
    f.objects.remove(oldest.id)?
    h.assert_true(f.repo().resume_line_origins(next, 1) is MissingObject)
    let bad = f.tree(_Object(2, "100644 x\x00" + middle.id)?, [])?
    let wrong = f.repo().line_origins(ObjectId._create(bad.id), "x", 1)
    h.assert_true(wrong is InvalidData)
    f.objects.remove(_Object(3, "A\nB\n")?.id)?
    h.assert_true(f.repo().line_origins(id, "x", 1) is MissingObject)
    let tree = _Object(2, "100644 x\x00" + absent.id)?
    let pin = f.add(_Fixture.commit(tree, [], "missing tree")?)
    h.assert_true(f.repo().line_origins(pin, "x", 1) is MissingObject)

class \nodoc\ iso _TestOriginMembership is UnitTest
  fun name(): String => "git/line-origins/membership"

  fun apply(h: TestHelper) ? =>
    for a in Range[USize].till(0, 8) do
      for b in Range[USize].till(0, 8) do
        for c in Range[USize].till(1, 8) do
          try _check(a, b, c)?
          else
            h.fail(a.string() + "/" + b.string() + "/" + c.string())
            error
          end
        end
      end
    end

  fun _body(mask: USize): String =>
    let body = recover iso String end
    for i in Range[USize].till(0, 3) do
      if (mask and (1 << i)) != 0 then
        body .> push('a' + i.u8()) .> push(10)
      end
    end
    consume body

  fun _check(a: USize, b: USize, c: USize) ? =>
    let f: _OriginFixture = _OriginFixture
    let root = f.commit(_body(a), [])?
    let mid = f.commit(_body(b), [root], "100755")?
    let tip = f.commit(_body(c), [mid])?
    let id = ObjectId._create(tip.id)
    let repo = f.repo()
    let limit: USize = 1 + (a % 2)
    var page = repo.line_origins(id, "x", limit) as LineOrigins
    var depth: USize = 0
    while true do
      depth = depth + page.edges
      if (page.tip != id) or (page.edges == 0) or (page.edges > limit) or
        (depth > 2)
      then
        error
      end
      var offset: USize = 0
      var more = false
      // Each distinct line stays in order. Its uninterrupted run of
      // presence determines its origin independently of the line diff.
      for i in Range[USize].till(0, 3) do
        let bit: USize = 1 << i
        if (c and bit) == 0 then continue end
        let value = page.lines(offset)?
        if (b and bit) == 0 then
          if (value as ObjectId) != id then error end
        elseif depth == 1 then
          if value isnt None then error end
          more = true
        else
          let expected = if (a and bit) == 0 then mid else root end
          if (value as ObjectId).hex != _Hex(expected.id) then error end
        end
        offset = offset + 1
      end
      if page.lines.size() != offset then error end
      if not more then
        if page.next isnt None then error end
        break
      end
      page = repo.resume_line_origins(page.next as OriginCursor, limit)
        as LineOrigins
    end

class \nodoc\ iso _TestOriginLimits is UnitTest
  fun name(): String => "git/line-origins/limits"

  fun apply(h: TestHelper) ? =>
    let f: _OriginFixture = _OriginFixture
    let root = f.commit("x", [])?
    var current = root
    for i in Range[USize].till(0, 1001) do
      current = f.commit("x", [current])?
    end
    let repo = f.repo()
    let pin = ObjectId._create(current.id)
    let page = repo.line_origins(pin, "x", 1000) as LineOrigins
    h.assert_eq[USize](1000, page.edges)
    h.assert_true(page.lines(0)? is None)
    let done = repo.resume_line_origins(page.next as OriginCursor, 1)
      as LineOrigins
    h.assert_true(done.next is None)
    h.assert_eq[String](_Hex(root.id), (done.lines(0)? as ObjectId).hex)
    let huge = f.commit("a\n".mul(2050), [])?
    let small = f.commit("x", [huge])?
    let fail = f.repo().line_origins(ObjectId._create(small.id), "x", 1)
    h.assert_true(fail is InvalidData)
    _limit(h, "\n".mul(100_000), 100_000)?
    _limit(h, "x".mul(16_777_216), 1)?

  fun _limit(h: TestHelper, data: String, count: USize) ? =>
    let f: _OriginFixture = _OriginFixture
    let root = f.commit(data, [])?
    let over = f.commit(data + "z", [])?
    let child = f.commit(data, [over])?
    let repo = f.repo()
    let pin = ObjectId._create(root.id)
    let page = repo.line_origins(pin, "x", 1) as LineOrigins
    h.assert_eq[USize](count, page.lines.size())
    h.assert_eq[USize](0, page.edges)
    h.assert_true(page.next is None)
    h.assert_true((page.lines(count - 1)? as ObjectId) == pin)
    for item in [over; child].values() do
      let id = ObjectId._create(item.id)
      h.assert_true(repo.line_origins(id, "x", 1) is InvalidData)
    end
