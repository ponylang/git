use "pony_test"

class \nodoc\ iso _TestNewBranch is UnitTest
  fun name(): String => "git/new-branch"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "base")?
    let annotation = _Object(4, "object " + _Hex(tip.id) + "\ntype commit\n")?
    let objects: Array[_Object] val = recover val [tree; tip; annotation] end
    let view = _Fixture.snapshot(annotation, objects)?
    let bot = Signature("CI", "ci@example.org", 42)?
    let branch = "refs/heads/topic"
    let file = Put("a", "data")
    let ad = _Fixture.ad(view.commit.hex)
    let taken = _Fixture.ad(view.commit.hex, branch)
    for ref_name in ["bad"; "refs/tags/x"; "refs/heads/.."].values() do
      h.assert_true(view.create_branch(ref_name) is InvalidRequest)
      let bad = view.edit_new_branch(ref_name, [file], bot, "m")
      h.assert_true(bad is InvalidRequest)
    end
    let direct = view.create_branch(branch) as Update
    h.assert_true(direct.old_id is None)
    h.assert_true((direct.new_id as ObjectId) == view.commit)
    h.assert_true(direct.push(taken) is StaleRef)
    let header: String =
      _Names.zero() + " " + view.commit.hex + " " + branch +
      "\x00report-status\n"
    let pack = _WritePack(recover val [] end)?
    let body = (direct.push(ad) as Push).body
    h.assert_eq[String](_Packet(header) + "0000" + pack, body)
    let edited = view.edit_new_branch(branch, [file], bot, "m") as Update
    h.assert_eq[String](branch, edited.name)
    h.assert_true(edited.old_id is None)
    h.assert_true(edited.push(taken) is StaleRef)
    let normal = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    let existing = normal.edit([file], bot, "m") as Update
    h.assert_true((existing.old_id as ObjectId) == view.commit)
    h.assert_true((existing.new_id as ObjectId) == (edited.new_id as ObjectId))
    h.assert_true(view.edit_new_branch(branch, [], bot, "m") is NoChanges)
    let conflict = view.edit_new_branch(branch, [file; Remove("a")], bot, "m")
    h.assert_true(conflict is InvalidRequest)
