use "pony_test"

class \nodoc\ iso _TestCommitInfo is UnitTest
  fun name(): String => "git/commit-info"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let base = _Fixture.commit(tree, [], "")?
    let side = _Fixture.commit(tree, [base], "side")?
    let merge = _Fixture.commit(tree, [base; side], "merge\n")?
    let annotation = _Object(4, "object " + _Hex(merge.id) + "\ntype commit\n")?
    let objects: Array[_Object] val =
      recover val [tree; base; side; merge; annotation] end
    let view = _Fixture.snapshot(annotation, objects)?
    let result = view.info() as CommitInfo
    h.assert_eq[String](_Hex(merge.id), result.id.hex)
    h.assert_eq[String](_Hex(tree.id), result.tree.hex)
    h.assert_eq[String]("merge\n", result.message)
    h.assert_eq[USize](2, result.parents.size())
    h.assert_eq[String](_Hex(base.id), result.parents(0)?.hex)
    h.assert_eq[String](_Hex(side.id), result.parents(1)?.hex)
    let other = view.info(result.parents(1)?) as CommitInfo
    h.assert_eq[String]("side", other.message)
    h.assert_true(result.parents(0)? == other.parents(0)?)
    let root = view.info(other.parents(0)?) as CommitInfo
    h.assert_eq[USize](0, root.parents.size())
    h.assert_eq[String]("", root.message)
    h.assert_true(view.info(view.tip) is Unsupported)
    let shallow = _Fixture.snapshot(merge, recover val [tree; merge] end)?
    let first = (shallow.info() as CommitInfo).parents(0)?
    h.assert_true(shallow.info(first) is MissingObject)

class \nodoc\ iso _TestCommitHeaders is UnitTest
  fun name(): String => "git/commit-headers"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let start: String = "tree " + _Hex(tree.id) + "\n"
    let author = "Ann <a@example.org> 0 +0530"
    let committer = "Bob <b@example.org> 42 -0400"
    let who: String = "author " + author + "\ncommitter " + committer + "\n"
    let extra = "encoding latin1\ngpgsig first\n \n parent bogus\n last\n"
    let msg: String =
      recover val String .> append("\nbody\x00") .> push(255) end
    let tip = _Object(1, start + who + extra + "\n" + msg)?
    let view = _Fixture.snapshot(tip, recover val [tree; tip] end)?
    let info = view.info() as CommitInfo
    h.assert_eq[String](author, info.author)
    h.assert_eq[String](committer, info.committer)
    h.assert_eq[String](msg, info.message)

    let zero = _Names.zero()
    let invalid: Array[String] =
      [
        start + "parent bad\n" + who + "\n"
        start + "parent " + zero + "\n" + who + "\n"
        start + "author \ncommitter x\n\n"
        start + "author x\ncommitter \n\n"
        start + "committer x\nauthor y\n\n"
        start + who
        start + who + " continuation\n\n"
        start + who + "extra x\x00y\n\n"
        start + "author x\x00y\ncommitter z\n\n"
        start + who + "tree " + _Hex(tree.id) + "\n\n"
        start + who + "committer z\n\n"
        start + who + "author y\n\n"
        start + who + "parent " + _Hex(tip.id) + "\n\n"
        start + who + "unknown\nnext value\n\n"
        "tree " + zero + "\n" + who + "\n"
      ]
    for body in invalid.values() do
      h.assert_error({() ? => CommitInfo._parse(view.commit, body)? })
    end

    let line: String = "parent " + _Hex(tip.id) + "\n"
    let buf = recover iso String end
    buf.append(start)
    var i: USize = 0
    while i < 100_000 do
      buf.append(line)
      i = i + 1
    end
    let prefix: String = consume buf
    let full = CommitInfo._parse(view.commit, prefix + who + "\n")?
    h.assert_eq[USize](100_000, full.parents.size())
    h.assert_error(
      {() ? => CommitInfo._parse(view.commit, prefix + line + who + "\n")? })
