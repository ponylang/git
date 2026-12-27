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
    let raw: String = String.from_array([255; 0; 1])
    let long: String = "ab\n".mul(20_000)
    let joined: String = "ab ".mul(20_000)
    let cases: Array[(String, String, String)] =
      [
        ("", "", "")
        (" \t\n\r\n  ", "", "")
        ("subject", "subject", "")
        ("one\ntwo \t", "one two", "")
        ("\t title \t\r", "\t title", "")
        ("  first\n next   \n\n \n", "  first  next", "")
        ("\none\r\ntwo\r\n\r\n  body \r\n\n", "one two", "  body \r\n\n")
        ("a\n \t\n\n\t\n \tb", "a", " \tb")
        ("a\rb\nc\t d\n\nbody\n\nlast", "a\rb c\t d", "body\n\nlast")
        ("a\x0b\x0c\n\x0b\nb", "a\x0b\x0c \x0b b", "")
        (raw + "\n\n" + raw, raw, raw)
        (long + "\nend", joined.trim(0, joined.size() - 1), "end")
      ]
    for (original, title, rest) in cases.values() do
      let value = CommitInfo._parse(info.id, start + who + "\n" + original)?
      (let subject, let body) = value.message_parts()
      h.assert_eq[String](title, subject)
      h.assert_eq[String](rest, body)
      h.assert_eq[String](original, value.message)
    end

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

class \nodoc\ iso _TestCommitTimes is UnitTest
  fun name(): String => "git/commit-times"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let prefix: String = "tree " + _Hex(tree.id) + "\nauthor "
    let valid = "A <a@example.org> 1234567890 +0545"
    let late = "B <b@example.org> 18446744073709551615 -2359"
    let both = _info(prefix, valid, late)?
    let author = both.author_time() as GitTime
    h.assert_eq[U64](1234567890, author.seconds)
    h.assert_eq[I16](345, author.offset_minutes)
    let committer = both.committer_time() as GitTime
    h.assert_eq[U64](U64.max_value(), committer.seconds)
    h.assert_eq[I16](-1439, committer.offset_minutes)
    for zone in ["+0000"; "-0000"].values() do
      let epoch = GitTime._parse("A <> 0 " + zone)?
      h.assert_eq[U64](0, epoch.seconds)
      h.assert_eq[I16](0, epoch.offset_minutes)
    end
    let invalid: Array[String] =
      [
        "x 1 +0000"
        "A <> extra > 1 +0000"
        "A <>"
        "A <>1 +0000"
        "A <>  +0000"
        "A <>x1 +0000"
        "A <> 1x+0000"
        "A <> 18446744073709551620 +0000"
        "A <>  1 +0000"
        "A <> 1  +0000"
        "A <> 01 +0000"
        "A <> 1_2 +0000"
        "A <> -1 +0000"
        "A <> 18446744073709551616 +0000"
        "A <> 100000000000000000000 +0000"
        "A <> 1 -2400"
        "A <> 1 +1260"
        "A <> 1 00000"
        "A <> 1 +0A00"
        "A <> 1 +000/"
        "A <> 1 +000"
        "A <> 1 +0000 "
      ]
    for bad in invalid.values() do
      let info = _info(prefix, bad, valid)?
      h.assert_eq[String](bad, info.author)
      h.assert_true(info.author_time() is InvalidData, bad)
      h.assert_eq[I16](345, (info.committer_time() as GitTime).offset_minutes)
    end
    let partial = _info(prefix, valid, "bad")?
    h.assert_true(partial.committer_time() is InvalidData)
    h.assert_eq[U64](1234567890, (partial.author_time() as GitTime).seconds)

  fun _info(prefix: String, author: String, committer: String): CommitInfo ? =>
    let data: String = prefix + author + "\ncommitter " + committer + "\n\n"
    let obj = _Object(1, data)?
    CommitInfo._parse(ObjectId.from_hex(_Hex(obj.id))?, data)?
