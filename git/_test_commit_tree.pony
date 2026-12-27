use "collections"
use "pony_test"

class \nodoc\ iso _TestCommitTree is UnitTest
  fun name(): String => "git/commit-tree"

  fun apply(h: TestHelper) ? =>
    let tree = ObjectId.from_hex("a" * 40)?
    let author = Signature("A", "a@b", 0)?
    let bot = Signature("Bot", "ci@example.org", U64.max_value())?
    let prefix: String = "tree " + tree.hex + "\n"
    let who = "A <a@b> 0 +0000"
    let by = "Bot <ci@example.org> 18446744073709551615 +0000"
    let root: String = prefix + "author " + who + "\ncommitter " + who + "\n\nx"
    let first = CommitTree(tree, [], author, "x") as GitObject
    h.assert_true(first.kind is CommitKind)
    h.assert_eq[String](root, first.body)
    h.assert_true(first.id == ObjectId.from_body(CommitKind, root)?)
    h.assert_eq[USize](0, (first.parse() as CommitInfo).parents.size())
    let explicit = CommitTree(tree, [], author, "x", author) as GitObject
    h.assert_eq[String](root, explicit.body)
    let a = ObjectId.from_hex("f" * 40)?
    let b = ObjectId.from_hex("1" * 40)?
    let c = ObjectId.from_hex("b" * 40)?
    let parents = [a; b; c]
    let msg = "\nmerge π\r\n\n"
    let expected: String =
      prefix + "parent " + a.hex + "\nparent " + b.hex + "\nparent " +
      c.hex + "\nauthor " + who + "\ncommitter " + by + "\n\n" + msg
    let merge =
      CommitTree(tree, parents, author, msg where committer = bot) as GitObject
    h.assert_eq[String](expected, merge.body)
    h.assert_true(merge.id == ObjectId.from_body(CommitKind, expected)?)
    let info = merge.parse() as CommitInfo
    h.assert_true(tree == info.tree)
    h.assert_eq[USize](3, info.parents.size())
    h.assert_true((info.parents(0)? == a) and (info.parents(1)? == b) and
      (info.parents(2)? == c))
    h.assert_eq[String](who, info.author)
    h.assert_eq[String](by, info.committer)
    h.assert_eq[String](msg, info.message)
    let size = expected.size()
    let exact = CommitTree._write(tree, parents, author, msg, bot, size)
    h.assert_eq[String](expected, (exact as GitObject).body)
    for short in [USize(0); size - 1].values() do
      h.assert_true(
        CommitTree._write(tree, parents, author, msg, bot, short) is
          InvalidRequest)
    end
    _messages(h, tree, author, a)?
    _ids(h, tree, author, a, b)?

  fun _messages(h: TestHelper, tree: ObjectId, who: Signature, p: ObjectId) ? =>
    for n in Range[USize].till(1, 256) do
      let raw = String.from_array([n.u8(); 10; (256 - n).u8()])
      let child = CommitTree(tree, [p], who, raw) as GitObject
      let parsed = child.parse() as CommitInfo
      h.assert_eq[String](raw, parsed.message)
      h.assert_eq[USize](1, parsed.parents.size())
      h.assert_true(parsed.parents(0)? == p)
      let invalid: Array[String] val =
        ["\x00" + raw; raw + "\x00"; raw + "\x00x"]
      for bad in invalid.values() do
        h.assert_true(CommitTree(tree, [p], who, bad) is InvalidRequest)
      end
    end
    for text in [" "; "\n"; "author A\n\n"; "\r\n"].values() do
      let obj = CommitTree(tree, [p], who, text) as GitObject
      h.assert_eq[String](text, (obj.parse() as CommitInfo).message)
    end
    h.assert_true(CommitTree(tree, [], who, "") is InvalidRequest)

  fun _ids(
    h: TestHelper,
    tree: ObjectId,
    who: Signature,
    a: ObjectId,
    b: ObjectId)
    ?
  =>
    let raw: String = "100644 a\x00" + ("\x00" * 20)
    let items = GitObject.from_body(TreeKind, raw)?.parse()
    let zero = (items as Array[Entry] val)(0)?.id
    h.assert_true(CommitTree(zero, [], who, "x") is InvalidRequest)
    let same = ObjectId.from_hex("f" * 40)?
    for ps in [[zero]; [a; zero]; [zero; a]; [a; a]; [a; b; same]].values() do
      h.assert_true(CommitTree(tree, ps, who, "x") is InvalidRequest)
    end
    let ids = Array[ObjectId](100_001)
    for i in Range[USize].till(1, 100_001) do
      let digits = i.string()
      ids.push(ObjectId.from_hex(("0" * (40 - digits.size())) + digits)?)
    end
    let obj = CommitTree(tree, ids, who, "x") as GitObject
    let parents = (obj.parse() as CommitInfo).parents
    h.assert_eq[USize](100_000, parents.size())
    h.assert_true(ids(0)? == parents(0)?)
    h.assert_true(ids(99_999)? == parents(99_999)?)
    ids.push(ObjectId.from_hex(("0" * 34) + "100001")?)
    h.assert_true(CommitTree(tree, ids, who, "x") is InvalidRequest)
