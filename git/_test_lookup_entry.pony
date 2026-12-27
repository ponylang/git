use "pony_test"
use "collections"

class \nodoc\ iso _TestLookupEntry is UnitTest
  fun name(): String => "git/lookup-entry"

  fun apply(h: TestHelper) ? =>
    let blob = _Object(3, "absent")?
    let zero = _Hex.decode(_Names.zero())?
    let child = _Object(2, "100755 run\x00" + blob.id)?
    let body: String =
      "40000 dir\x00" + child.id + "100644 file\x00" + blob.id +
      "120000 link\x00" + blob.id + "160000 sub\x00" + zero
    let root = _Object(2, body)?
    let tip = _Fixture.commit(root, [], "entry")?
    let snap = _Fixture.snapshot(tip, recover val [tip; root; child] end)?
    _check(h, snap, "dir", "dir", "40000", child.id)?
    _check(h, snap, "dir/run", "run", "100755", blob.id)?
    _check(h, snap, "file", "file", "100644", blob.id)?
    _check(h, snap, "link", "link", "120000", blob.id)?
    _check(h, snap, "sub", "sub", "160000", zero)?
    for path in
      [ ""; "/dir"; "dir/"; "dir//run"; "dir/.."; ".git"; "dir/./run"
        "file/x"; "link/x"; "sub/x"; "dir/run\x00" ].values()
    do
      h.assert_true(snap.lookup_entry(path) is InvalidRequest, path)
    end
    h.assert_true(snap.lookup_entry("absent") is MissingPath)
    h.assert_true(snap.lookup_entry("dir/Run") is MissingPath)
    let partial = _Fixture.snapshot(tip, recover val [tip; root] end)?
    _check(h, partial, "dir", "dir", "40000", child.id)?
    h.assert_true(partial.lookup_entry("dir/run") is MissingObject)
    let bad = _Object(2, body + "invalid")?
    let head = _Fixture.commit(bad, [], "bad")?
    let broken = _Fixture.snapshot(head, recover val [head; bad] end)?
    h.assert_true(broken.lookup_entry("file") is InvalidData)
    // Each directory has a separate budget in a snapshot.
    let rows = recover iso String end
    rows.append("40000 dir\x00" + child.id)
    for n in Range[USize].till(100_000, 199_999) do
      rows .> append("100644 f") .> append(n.string())
        .> push(0) .> append(blob.id)
    end
    let data: String = consume rows
    let full = _DiffFixture(_Object(2, data)?, [child])?
    _check(h, full, "dir/run", "run", "100755", blob.id)?
    let over = _Object(2, data + "100644 z\x00" + blob.id)?
    let large = _DiffFixture(over, [child])?
    h.assert_true(large.lookup_entry("dir/run") is InvalidData)

  fun _check(
    h: TestHelper,
    view: Snapshot,
    path: String,
    basename: String,
    mode: String,
    raw: String)
    ?
  =>
    let found = view.lookup_entry(path) as Entry
    h.assert_eq[String](basename, found.name)
    h.assert_eq[String](mode, found.mode)
    h.assert_eq[String](_Hex(raw), found.id.hex)
