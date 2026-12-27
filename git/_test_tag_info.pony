use "pony_test"

class \nodoc\ iso _TestTagInfo is UnitTest
  fun name(): String => "git/tag-info"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "base")?
    let prefix: String = "object " + _Hex(tip.id) + "\ntype "
    let inner = _Object(4, prefix + "commit\ntag v1\n\n")?
    let who = "Ann <a@example.org> 42 -0330"
    let msg = "\xff\x00body\n-----BEGIN PGP SIGNATURE-----\n"
    let outer_body: String =
      "object " + _Hex(inner.id) + "\ntype tag\ntag outer\ntagger " + who +
      "\n\n" + msg
    let outer = _Object(4, outer_body)?
    let view =
      _Fixture.snapshot(outer, recover val [tree; tip; inner; outer] end)?
    let info = view.tag_info() as TagInfo
    h.assert_true(info.id == view.tip)
    h.assert_eq[String](_Hex(inner.id), info.target.hex)
    h.assert_true(info.target_kind is TagKind)
    h.assert_eq[String]("outer", info.name)
    h.assert_eq[String](who, info.tagger as String)
    let date = info.tagger_time() as GitTime
    h.assert_eq[U64](42, date.seconds)
    h.assert_eq[I16](-210, date.offset_minutes)
    h.assert_eq[String](msg, info.message)
    let nested = view.tag_info(info.target) as TagInfo
    h.assert_true(nested.target_kind is CommitKind)
    h.assert_true(nested.target == view.commit)
    h.assert_true(nested.tagger is None)
    h.assert_true(nested.tagger_time() is None)
    h.assert_eq[String]("", nested.message)
    h.assert_true(view.tag_info(view.commit) is None)
    let plain = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    h.assert_true(plain.tag_info() is None)
    h.assert_true(plain.tag_info(info.id) is MissingObject)

    let blob = _read(tip, tree, prefix + "blob\ntag b\ntagger text\n\n")?
      as TagInfo
    h.assert_true(blob.target_kind is BlobKind)
    h.assert_true(blob.tagger_time() is InvalidData)
    let dir = _read(tip, tree, prefix + "tree\ntag t\n\n")? as TagInfo
    h.assert_true(dir.target_kind is TreeKind)
    let invalid: Array[String] =
      [
        "object bad\ntype commit\ntag a\n\n"
        "object " + _Names.zero() + "\ntype tag\ntag b\n\n"
        prefix + "unknown\ntag a\n\n"
        prefix + "commit\ntag \n\n"
        prefix + "commit\ntag a\x00b\n\n"
        prefix + "commit\ntag a\ntagger \n\n"
        prefix + "commit\ntag a\ntagger a\ntagger b\n\n"
        prefix + "commit\ntag a\n"
        prefix + "commit\ntag a\nbody\n"
      ]
    for body in invalid.values() do
      h.assert_true(_read(tip, tree, body)? is InvalidData)
    end

  fun _read(tip: _Object, tree: _Object, body: String)
    : (TagInfo | None | GitError) ?
  =>
    let obj = _Object(4, body)?
    let view = _Fixture.snapshot(tip, recover val [tree; tip; obj] end)?
    view.tag_info(ObjectId.from_hex(_Hex(obj.id))?)
