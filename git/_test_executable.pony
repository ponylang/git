use "pony_test"

class \nodoc\ iso _TestExecutable is UnitTest
  fun name(): String => "git/put-executable"

  fun apply(h: TestHelper) ? =>
    let bot = Signature("A", "a@b", 1)?
    let branch = "refs/heads/main"
    let blob = _Object(3, "script")?
    let normal = _Object(2, "100644 run\x00" + blob.id)?
    let executable = _Object(2, "100755 run\x00" + blob.id)?
    let base = _Fixture.commit(normal, [], "base")?
    let tip = _Fixture.commit(executable, [base], "mode")?
    let view = _Fixture.snapshot(base, recover val [base; normal; blob] end)?
    let next =
      _Fixture.snapshot(
        tip, recover val [tip; executable; blob; base; normal] end)?
    let set = Put.with_executable("run", blob.body, true)
    let clear = Put.with_executable("run", blob.body, false)
    let keep = Put("run", blob.body)
    let edit = view.edit([set], bot, "mode") as Update
    h.assert_true((edit.new_id as ObjectId) == next.commit)
    h.assert_false(_Sent(h, view, edit)?.contains(blob.id))
    h.assert_true(view.edit([clear], bot, "mode") is NoChanges)
    h.assert_true(next.edit([set], bot, "mode") is NoChanges)
    h.assert_true(next.edit([keep], bot, "mode") is NoChanges)
    let again = next.edit([clear], bot, "clear") as Update
    let expected = _Fixture.commit(normal, [tip], "clear")?
    h.assert_eq[String](_Hex(expected.id), (again.new_id as ObjectId).hex)
    let replay = view.replay(view, [set], bot, "mode") as Update
    h.assert_true((replay.new_id as ObjectId) == next.commit)
    h.assert_true(next.replay(view, [clear], bot, "clear") is Conflict)
    h.assert_true(next.replace_all_files([set], bot, "mode") is NoChanges)
    let created = CreateBranch(branch, [set], bot, "mode") as Update
    let first = _Fixture.commit(executable, [], "mode")?
    h.assert_eq[String](_Hex(first.id), (created.new_id as ObjectId).hex)

    let nested = Put.with_executable("bin/run", blob.body, true)
    let fresh = view.edit_new_branch("refs/heads/new", [nested], bot, "new")
      as Update
    let tree = _Object(2, "40000 bin\x00" + executable.id + normal.body)?
    let child = _Fixture.commit(tree, [base], "new")?
    h.assert_eq[String](_Hex(child.id), (fresh.new_id as ObjectId).hex)
    for mode in ["120000"; "160000"].values() do
      let linked = _Object(2, mode + " run\x00" + blob.id)?
      let commit = _Fixture.commit(linked, [], "other")?
      let source = _Fixture.snapshot(commit, recover val [commit; linked] end)?
      h.assert_true(source.edit([set], bot, "mode") is InvalidRequest)
    end
