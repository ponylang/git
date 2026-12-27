use "pony_test"

class \nodoc\ iso _TestReplaceTag is UnitTest
  fun name(): String => "git/replace-tag"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "tip")?
    let hex = _Hex(tip.id)
    let body: String = "object " + hex + "\ntype commit\ntag v1\n\nv1"
    let obj = _Object(4, body)?
    let view = _Fixture.snapshot(obj, recover val [tree; tip; obj] end)?
    let ref_name = "refs/tags/latest-release"
    let ad = _Fixture.ad(view.tip.hex, ref_name)
    let old = (Discover.upload(ad) as Remote).tag_ref(ref_name) as TagRef
    let change = view.replace_tag_with_commit(old) as Update
    h.assert_eq[String](ref_name, change.name)
    h.assert_eq[String](view.tip.hex, (change.old_id as ObjectId).hex)
    h.assert_eq[String](view.commit.hex, (change.new_id as ObjectId).hex)
    let receive = _TagPair.ad(old, "report-status")
    let push = change.push(receive) as Push
    let expected: String =
      view.tip.hex + " " + hex + " " + ref_name + "\x00report-status\n"
    let pack = _WritePack(recover val [] end)?
    h.assert_eq[String](_Packet(expected) + "0000" + pack, push.body)
    h.assert_true(change.push(_TagPair.ad(old, "")) is Unsupported)
    h.assert_true(change.push(_Fixture.ad(hex)) is StaleRef)
    h.assert_true(change.push(_Fixture.ad(hex, ref_name)) is StaleRef)
    h.assert_true(push.finish("") is UnknownOutcome)
    let unpack = _Packet("unpack ok\n")
    let rejected = _Packet("ng " + ref_name + " denied\n")
    h.assert_true(push.finish(unpack + rejected + "0000") is Rejected)
    let mixed = _Packet("ng " + ref_name + " denied\nok " + ref_name + "\n")
    h.assert_true(push.finish(unpack + mixed + "0000") is UnknownOutcome)
    let bad = _Packet("unpack ok\x00extra\n")
    h.assert_true(push.finish(bad + rejected + "0000") is UnknownOutcome)
    let ok = _Packet("ok " + ref_name + "\n")
    h.assert_true(push.finish(unpack + ok + "0000") is None)
    let latest = Discover.upload(_Fixture.ad(hex, ref_name)) as Remote
    let current = latest.tag_ref(ref_name) as TagRef
    h.assert_true(view.replace_tag_with_commit(current) is NoChanges)
    h.assert_true((view.tag_commit(ref_name) as Update).old_id is None)
