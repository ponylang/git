use "pony_test"

class \nodoc\ iso _TestFastForward is UnitTest
  fun name(): String => "git/fast-forward"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let base = _Fixture.commit(tree, [], "root")?
    let main = _Fixture.commit(tree, [base], "main")?
    let side = _Fixture.commit(tree, [base], "side")?
    let tip = _Fixture.commit(tree, [main; side], "merge")?
    let annotation = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let objects: Array[_Object] val =
      recover val [tree; base; main; side; tip; annotation] end
    let view = _Fixture.snapshot(annotation, objects)?
    let branch = "refs/heads/release"
    let old = ObjectId.from_hex(_Hex(side.id))?
    for invalid in ["HEAD"; "refs/tags/v"; "refs/heads/.."].values() do
      h.assert_true(view.fast_forward(invalid, view.commit) is InvalidRequest)
    end
    h.assert_true(view.fast_forward(branch, view.commit) is NoChanges)
    let update = view.fast_forward(branch, old) as Update
    h.assert_eq[String](branch, update.name)
    h.assert_true((update.old_id as ObjectId) == old)
    h.assert_true((update.new_id as ObjectId) == view.commit)
    let push = update.push(_Fixture.ad(old.hex, branch)) as Push
    let header: String =
      old.hex + " " + view.commit.hex + " " + branch + "\x00report-status\n"
    let pack = _WritePack(recover val [] end)?
    h.assert_eq[String](_Packet(header) + "0000" + pack, push.body)
    h.assert_true(update.push(_Fixture.ad(old.hex)) is StaleRef)
    h.assert_true(update.push(_Fixture.ad(view.commit.hex, branch)) is StaleRef)
    let pinned = ReadPack(_WritePack(objects)?, _Hex(tip.id)) as Snapshot
    let root = ObjectId._create(base.id)
    let advance = pinned.fast_forward(branch, root) as Update
    h.assert_true((advance.old_id as ObjectId) == root)
    h.assert_true((advance.new_id as ObjectId) == view.commit)
    let other = _Fixture.snapshot(main, objects)?
    h.assert_true(other.fast_forward(branch, old) is Conflict)
    h.assert_true(other.fast_forward(branch, view.commit) is Conflict)
    let shallow = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    h.assert_true(shallow.fast_forward(branch, old) is MissingObject)
    let bad = _Fixture.commit(tree, [tree], "bad parent")?
    let invalid = _Fixture.snapshot(bad, recover val [tree; bad] end)?
    h.assert_true(invalid.fast_forward(branch, old) is InvalidData)
