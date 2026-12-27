use "collections"
use "pony_test"

class \nodoc\ iso _TestSignatureOffsets is UnitTest
  fun name(): String => "git/signature-offsets"

  fun apply(h: TestHelper) ? =>
    let tree = ObjectId.from_hex("a" * 40)?
    _roundtrip(h, tree)?
    let cases: Array[(I16, String)] val =
      [ (-1439, "-2359"); (-330, "-0530"); (-60, "-0100"); (-59, "-0059")
        (-1, "-0001"); (0, "+0000"); (1, "+0001"); (59, "+0059")
        (60, "+0100"); (61, "+0101"); (1439, "+2359") ]
    for (minutes, code) in cases.values() do
      let who = Signature.with_offset_minutes("A", "b", 42, minutes)?
      h.assert_eq[String]("A <b> 42 " + code + "\n", who._format())
    end
    let invalid: Array[I16] val =
      [I16.min_value(); -1440; 1440; I16.max_value()]
    for offset in invalid.values() do
      h.assert_error(
        {()? => Signature.with_offset_minutes("A", "b", 0, offset)? },
        offset.string())
    end
    _fields(h)?
    _zero(h, tree)?
    _roles(h, tree)?

  fun _roundtrip(h: TestHelper, tree: ObjectId) ? =>
    for n in Range[I16].till(-1439, 1440) do
      let who = Signature.with_offset_minutes("A", "b", 42, n)?
      let obj = CommitTree(tree, [], who, "x") as GitObject
      let info = obj.parse() as CommitInfo
      let ctx = n.string()
      if not h.assert_eq[String](info.author, info.committer, ctx) then
        return
      end
      for time in [info.author_time(); info.committer_time()].values() do
        let date = time as GitTime
        if not h.assert_eq[I16](n, date.offset_minutes, ctx) then return end
        if not h.assert_eq[U64](42, date.seconds, ctx) then return end
      end
    end

  fun _fields(h: TestHelper) ? =>
    let full: String = ("π" * 511) + " x"
    let fields: Array[String] val =
      [ ""; " a"; "a "; "a\n"; "a\x00b"; "\x1f"; "\x7f"; "<"; ">"; full + "x" ]
    for bad in fields.values() do
      h.assert_error({()? => Signature(bad, "b", 1)? })
      h.assert_error({()? => Signature("a", bad, 1)? })
      h.assert_error({()? => Signature.with_offset_minutes(bad, "b", 1, 1)? })
      h.assert_error({()? => Signature.with_offset_minutes("a", bad, 1, 1)? })
    end
    let prefix: String = full + " <" + full + "> 1 "
    let utc = Signature(full, full, 1)?
    let east = Signature.with_offset_minutes(full, full, 1, 1)?
    h.assert_eq[String](prefix + "+0000\n", utc._format())
    h.assert_eq[String](prefix + "+0001\n", east._format())

  fun _zero(h: TestHelper, tree: ObjectId) ? =>
    let prefix: String = "tree " + tree.hex + "\nauthor A <b> 42 "
    let rest = "0000\ncommitter A <b> 42 +0000\n\nx"
    let old = GitObject.from_body(CommitKind, prefix + "-" + rest)?
    let info = old.parse() as CommitInfo
    h.assert_eq[String]("A <b> 42 -0000", info.author)
    let date = info.author_time() as GitTime
    let who =
      Signature.with_offset_minutes(
        "A", "b", date.seconds, date.offset_minutes)?
    let fresh = CommitTree(tree, [], who, "x") as GitObject
    let utc = CommitTree(tree, [], Signature("A", "b", 42)?, "x") as GitObject
    h.assert_eq[String](prefix + "+" + rest, fresh.body)
    h.assert_true(fresh.id == utc.id)
    h.assert_false(old.id == fresh.id)

  fun _roles(h: TestHelper, tree: ObjectId) ? =>
    let a = Signature.with_offset_minutes("A", "b", 0, -210)?
    let b = Signature.with_offset_minutes("B", "c", U64.max_value(), 345)?
    let obj = CommitTree(tree, [], a, "x", b) as GitObject
    let info = obj.parse() as CommitInfo
    h.assert_eq[String]("A <b> 0 -0330", info.author)
    h.assert_eq[String]("B <c> 18446744073709551615 +0545", info.committer)
    let empty = _Object(2, "")?
    let tip = _Fixture.commit(empty, [], "x")?
    let view = _Fixture.snapshot(tip, recover val [empty; tip] end)?
    let by = Signature.with_offset_minutes("A", "b", 1, -1)?
    let update = view.annotate("refs/tags/v1", by, "test") as Update
    let body: String =
      "object " + view.commit.hex + "\ntype commit\ntag v1\n" +
      "tagger A <b> 1 -0001\n\ntest"
    let expected = ObjectId.from_body(TagKind, body)?
    h.assert_true(expected == (update.new_id as ObjectId))
