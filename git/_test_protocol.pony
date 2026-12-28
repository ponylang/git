use "collections"
use "pony_test"

primitive \nodoc\ _Fixture
  fun ad(id: String, name: String = "refs/heads/main"): String =>
    _Packet(id + " " + name + "\x00report-status delete-refs\n") + "0000"

  fun commit(tree: _Object, parents: Array[_Object] box, note: String)
    : _Object ?
  =>
    let buf = recover iso String end
    buf.append("tree " + _Hex(tree.id) + "\n")
    for p in parents.values() do buf.append("parent " + _Hex(p.id) + "\n") end
    buf.append("author A <a@b> 1 +0000\ncommitter A <a@b> 1 +0000\n\n" + note)
    _Object(1, consume buf)?

  fun nested(file: _Object, leaf: String, count: USize): Snapshot ? =>
    let items = recover iso Array[_Object] end
    var tree = _Object(2, "100644 " + leaf + "\x00" + file.id)?
    items.push(tree)
    for i in Range[USize].till(1, count) do
      tree = _Object(2, "40000 a\x00" + tree.id)?
      items.push(tree)
    end
    let tip = _Fixture.commit(tree, [], "deep")?
    items.push(tip)
    _Fixture.snapshot(tip, consume items)?

  fun snapshot(tip: _Object, list: Array[_Object] val): Snapshot ? =>
    let remote = Discover.upload(ad(_Hex(tip.id))) as Remote
    let fetch = remote.fetch("refs/heads/main") as Fetch
    fetch.finish("0008NAK\n" + _WritePack(list)?) as Snapshot

class \nodoc\ iso _TestDiscovery is UnitTest
  fun name(): String => "git/discovery"

  fun apply(h: TestHelper) ? =>
    let zero = _Names.zero()
    let hex: String = "1" + zero.trim(1)
    let tag_name = "refs/tags/v1"
    let peeled: String = "2" + zero.trim(1)
    let raw: String =
      _Packet(hex + " " + tag_name + "\x00ofs-delta\n") +
      _Packet(peeled + " " + tag_name + "^{}\n") + "0000"
    let header: String = _Packet("# service=git-upload-pack\n") + "0000"
    let remote = Discover.upload(header + raw) as Remote
    h.assert_eq[USize](1, remote.refs.size())
    h.assert_eq[String](hex, remote.refs(tag_name)?.hex)
    h.assert_true(remote.fetch("unknown") is MissingRef)
    let fetch = remote.fetch(tag_name) as Fetch
    h.assert_eq[String](
      _Packet("want " + hex + " ofs-delta\n") + "00000009done\n",
      fetch.body)
    let pack = _WritePack(recover val [] end)?
    h.assert_true(fetch.finish("0008NAK\n" + pack) is MissingObject)
    h.assert_true(fetch.finish("0008ACK\n" + pack) is InvalidData)
    h.assert_true(remote.fetch(tag_name, 1) is Unsupported)
    let caps = _Packet(hex + " HEAD\x00shallow\n")
    let boundary = _Packet("shallow " + hex)
    let limited: String = caps + boundary
    let ad = Discover.upload(limited + "0000") as Remote
    h.assert_eq[USize](1, ad.refs.size())
    let server = Discover.upload(caps + "0000") as Remote
    let shallow = server.fetch("HEAD", 65535) as Fetch
    h.assert_eq[String](
      _Packet("want " + hex + " shallow\n") + _Packet("deepen 65535\n") +
      "00000009done\n", shallow.body)
    let result: String = "00000008NAK\n" + pack
    h.assert_true(shallow.finish(result) is MissingObject)
    h.assert_true(shallow.finish("0008NAK\n" + pack) is InvalidData)
    let bad_line = _Packet("shallow x")
    h.assert_true(shallow.finish(bad_line + result) is InvalidData)
    h.assert_true(_Names.valid("refs/x"))
    h.assert_true(_Names.valid("refs/heads/topic./child"))
    h.assert_true(_Names.valid("refs/heads/a.locked/child"))
    h.assert_true(_Names.valid("refs/heads/a.loCK/child"))
    h.assert_false(_Names.valid("refs/heads/a.lock/child"))
    h.assert_false(_Names.valid("refs/heads/.a/child"))
    h.assert_false(_Names.valid("refs/heads/a/"))
    h.assert_false(_Names.valid("refs/heads/topic."))
    let suffix = recover val String.from_array(Array[U8].init(120, 1013)) end
    let longest: String = "refs/heads/" + suffix
    let full = Discover.upload(_Fixture.ad(hex, longest)) as Remote
    h.assert_eq[String](hex, full.refs(longest)?.hex)
    let empty = Discover.upload(_Fixture.ad(zero, "capabilities^{}")) as Remote
    h.assert_eq[USize](0, empty.refs.size())
    let upper: String = "A" + hex.trim(1)
    let mixed = Discover.upload(_Fixture.ad(upper)) as Remote
    h.assert_eq[String](upper.lower(), mixed.refs("refs/heads/main")?.hex)
    let zero_ad = _Packet(zero + " capabilities^{}\x00report-status\n")
    let edge = _Packet("shallow " + upper)
    let bare = Discover.upload(zero_ad + edge + "0000") as Remote
    h.assert_eq[USize](0, bare.refs.size())
    for bad in
      [ as String: "0001"
        zero_ad + _Packet(hex + " refs/heads/x") + "0000"
        "fff0"; raw + "0000"; _Fixture.ad(zero)
        _Packet("# service=git-receive-pack\n") + "0000" + raw
        limited + _Packet(hex + " refs/heads/x") + "0000"
        caps + _Packet("shallow x") + "0000"
        caps + _Packet(hex + " HEAD\n") + "0000"
        _Fixture.ad(hex, "refs/tags/x\n")
        _Fixture.ad("z" + hex.trim(1))
        _Fixture.ad(hex, longest + "x")
        _Fixture.ad(hex, "refs/heads/../bad")
        _Fixture.ad(hex, "refs/heads/main.lock")
        _Fixture.ad(hex, "refs/heads/.bad")
        _Fixture.ad(hex, "refs/heads/name:other")
        _Fixture.ad(hex, "refs/heads/a//b")
        _Fixture.ad(hex, "refs/heads/main/")].values()
    do
      h.assert_true(Discover.upload(bad) is InvalidData, bad)
    end

class \nodoc\ iso _TestPush is UnitTest
  fun name(): String => "git/push"

  fun apply(h: TestHelper) ? =>
    let name' = "refs/tags/test"
    let hex: String = "1" + _Names.zero().trim(1)
    let ad = _Fixture.ad(hex, name')
    let remote = Discover.upload(ad) as Remote
    let del = remote.delete_tag(name') as Update
    h.assert_true(remote.delete_tag("HEAD") is InvalidRequest)
    h.assert_true(del.push(_Fixture.ad(hex)) is StaleRef)
    let no_delete: String =
      _Packet(hex + " " + name' + "\x00report-status\n") + "0000"
    h.assert_true(del.push(no_delete) is Unsupported)
    h.assert_true(del.push("0000") is Unsupported)
    let changed = _Fixture.ad("2" + hex.trim(1), name')
    h.assert_true(del.push(changed) is StaleRef)
    let hint = _Packet(hex + " .have\n")
    let hints: String = ad.trim(0, ad.size() - 4) + hint + hint + "0000"
    h.assert_true(Discover.upload(hints) is InvalidData)
    let hinted = del.push(hints) as Push
    let push = del.push(ad) as Push
    h.assert_eq[String](push.body, hinted.body)
    let limited: String =
      ad.trim(0, ad.size() - 4) + _Packet("shallow " + hex) + "0000"
    h.assert_eq[String](push.body, (del.push(limited) as Push).body)
    let unpack = _Packet("unpack ok\n")
    let ok = _Packet("ok " + name' + "\n")
    let ng = _Packet("ng " + name' + " stale\n")
    h.assert_true(push.finish(unpack + ok + "0000") is None)
    h.assert_true(push.finish(unpack + ng + "0000") is Rejected)
    h.assert_true(push.finish(unpack + ok + "00000000") is None)
    h.assert_true(push.finish(unpack + ng + "00000000") is Rejected)
    for bad in
      [ as String: ""; unpack; unpack + ok; unpack + "00000000"
        unpack + ok + "00000001"
        unpack + ok + "0000000"; unpack + ok + "000000000000"
        unpack + ok + "00000000x"; unpack + ok + "0000" + ng + "0000"
        unpack + _Packet("ng " + name' + " \n") + "0000"
        _Packet("unpack \n") + ng + "0000"
        unpack + _Packet("ok refs/tags/other\n") + "0000"
        _Packet("unpack error\n") + ok + "0000"].values()
    do
      h.assert_true(push.finish(bad) is UnknownOutcome)
    end

class \nodoc\ iso _TestHeadTarget is UnitTest
  fun name(): String => "git/head-target"

  fun apply(h: TestHelper) ? =>
    let key = "symref=HEAD:"
    let tagname = "refs/tags/saved"
    let mapping: String = key + tagname
    let other = "symref=HEAD2:refs/heads/main"
    h.assert_true(_remote(other)?.head_target() is None)
    let one = _remote(other + " " + mapping + " " + mapping)?
    h.assert_eq[String](tagname, one.head_target() as String)
    h.assert_eq[USize](0, one.refs.size())
    for bad in
      [ as String: "symref=HEAD"; key; key + "main"; key + "refs/a..b"
        mapping + " " + key + "refs/heads/b"
        mapping + " " + key + "HEAD" ].values()
    do
      h.assert_true(_remote(bad)?.head_target() is InvalidData, bad)
    end

  fun _remote(caps: String): Remote ? =>
    let ad = _Packet(_Names.zero() + " capabilities^{}\x00" + caps)
    Discover.upload(ad + "0000") as Remote
