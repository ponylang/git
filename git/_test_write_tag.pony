use "collections"
use "pony_test"

class \nodoc\ iso _TestWriteTag is UnitTest
  fun name(): String => "git/write-tag"

  fun apply(h: TestHelper) ? =>
    let id = ObjectId.from_hex(("0" * 39) + "1")?
    let who = Signature("A", "a@b", 1)?
    let full = "refs/tags/refs/tags/v1"
    let kinds: Array[(TagTargetKind, String)] val =
      [ (BlobKind, "blob"); (TagKind, "tag"); (TreeKind, "tree")
        (CommitKind, "commit")]
    for (kind, wire) in kinds.values() do
      let header: String =
        "object " + id.hex + "\ntype " + wire +
        "\ntag refs/tags/v1\ntagger A <a@b> 1 +0000\n\n"
      let msg = String.from_array([255; 0; 10; 33])
      let expected: String = header + msg
      let obj = WriteTag(id, kind, full, who, msg) as GitObject
      h.assert_true(obj.kind is TagKind)
      h.assert_eq[String](expected, obj.body)
      h.assert_true(obj.id == ObjectId.from_body(TagKind, expected)?)
      let info = obj.parse() as TagInfo
      h.assert_true(info.target == id)
      h.assert_true(info.target_kind is kind)
      h.assert_eq[String]("refs/tags/v1", info.name)
      h.assert_eq[String]("A <a@b> 1 +0000", info.tagger as String)
      h.assert_eq[String](msg, info.message)
      for text in [""; msg].values() do
        let n = header.size() + text.size()
        let exact = WriteTag._write(id, kind, full, who, text, n)
        h.assert_eq[String](header + text, (exact as GitObject).body)
        let short = WriteTag._write(id, kind, full, who, text, n - 1)
        h.assert_true(short is InvalidRequest)
      end
    end
    _messages(h, id, who)?
    _inputs(h, id, who)?
    _update(h, who)?

  fun _messages(h: TestHelper, id: ObjectId, who: Signature) ? =>
    let messages: Array[String] =
      [""; "\x00"; "\nhi\r\n\n"; "-----BEGIN PGP SIGNATURE-----\n"]
    for i in Range[USize].till(0, 256) do
      messages.push(String.from_array([1; i.u8(); 2]))
    end
    for msg in messages.values() do
      let obj =
        WriteTag(id, TagKind, "refs/tags/-release", who, msg) as GitObject
      let info = obj.parse() as TagInfo
      h.assert_eq[String]("-release", info.name)
      h.assert_eq[String](msg, info.message)
      h.assert_true(_Suffix(obj.body, "\n\n" + msg))
    end

  fun _inputs(h: TestHelper, id: ObjectId, who: Signature) ? =>
    let raw: String = "100644 a\x00" + ("\x00" * 20)
    let items = GitObject.from_body(TreeKind, raw)?.parse()
    let zero = (items as Array[Entry] val)(0)?.id
    let full: String = "refs/tags/" + ("z" * 1014)
    let obj = WriteTag(id, BlobKind, full, who, "msg") as GitObject
    h.assert_eq[String]("z" * 1014, (obj.parse() as TagInfo).name)
    h.assert_true(WriteTag(zero, BlobKind, full, who, "msg") is InvalidRequest)
    let bad: Array[String] val =
      [ ""; "v1"; "refs/heads/v1"; "refs/tags/"; "refs/tags/a..b"
        "refs/tags/a.lock"; "refs/tags/a//b"; "refs/tags/a\nb"
        "refs/tags/a\x00b"; full + "z"]
    for ref_name in bad.values() do
      let result = WriteTag(id, BlobKind, ref_name, who, "msg")
      h.assert_true(result is InvalidRequest)
    end

  fun _update(h: TestHelper, who: Signature) ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "base")?
    let note =
      _Object(4, "object " + _Hex(tip.id) + "\ntype commit\ntag v\n\n")?
    let view = _Fixture.snapshot(note, recover val [tree; tip; note] end)?
    let full = "refs/tags/releases/v1"
    let obj = WriteTag(view.commit, CommitKind, full, who, "note") as GitObject
    let update = view.annotate(full, who, "note") as Update
    h.assert_true(obj.id == (update.new_id as ObjectId))
    let sent = _Sent(h, view, update)?
    let item = sent(obj.id._raw()?)?
    h.assert_eq[U8](4, item.kind)
    h.assert_eq[String](obj.body, item.body)
    h.assert_true(view.annotate("refs/heads/v", who, "note") is InvalidRequest)
    let bytes = recover val Array[U8].init('x', _Commit.limit()) end
    let large = String.from_array(bytes)
    h.assert_true(view.annotate(full, who, large) is InvalidRequest)
