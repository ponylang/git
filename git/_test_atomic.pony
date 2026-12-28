use "pony_test"

class \nodoc\ iso _TestTagRef is UnitTest
  fun name(): String => "git/tag-ref"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "tip")?
    let hex = _Hex(tip.id)
    let obj = _Object(4, "object " + hex + "\ntype commit\ntag v1\n\nv1")?
    let pack = _WritePack(recover val [tree; tip; obj] end)?
    let tag' = "refs/tags/v1"
    for target in [tip; obj].values() do
      let id = _Hex(target.id)
      let peeled =
        if id == hex then "" else _Packet(hex + " " + tag' + "^{}\n") end
      let remote = Discover.upload(
        _Packet(id + " " + tag' + "\x00\n") + peeled + "0000") as Remote
      let f = remote.fetch(tag') as Fetch
      let view = f.finish("0008NAK\n" + pack) as Snapshot
      h.assert_eq[String](hex, view.commit.hex)
      let who = Signature("CI", "a@b", 1)?
      let next = "refs/tags/v2"
      let base = ReadPack(pack, hex) as Snapshot
      let expected = base.annotate(next, who, "next") as Update
      let trigger = view.tag_ref() as TagRef
      let pair =
        view.annotate_and_delete_tag(next, who, "next", trigger) as AtomicTags
      h.assert_eq[String](
        (expected.new_id as ObjectId).hex, pair.created_id.hex)
      h.assert_eq[String](id, pair.deleted.id.hex)
      for seen in
        [remote.tag_ref(tag') as TagRef; view.tag_ref() as TagRef].values()
      do
        h.assert_eq[String](tag', seen.name)
        h.assert_eq[String](id, seen.id.hex)
      end
      h.assert_true(remote.tag_ref("refs/tags/missing") is MissingRef)
      for bad in
        ["HEAD"; "refs/heads/x"; "v1"; tag' + "^{}"; tag' + ".."].values()
      do
        h.assert_true(remote.tag_ref(bad) is InvalidRequest)
      end
    end
    for ref' in ["HEAD"; "refs/heads/main"].values() do
      let r = Discover.upload(_Fixture.ad(hex, ref')) as Remote
      let s = (r.fetch(ref') as Fetch).finish("0008NAK\n" + pack) as Snapshot
      h.assert_true(s.tag_ref() is InvalidRequest)
    end
    h.assert_true((ReadPack(pack, hex) as Snapshot).tag_ref() is InvalidRequest)

primitive \nodoc\ _TagPair
  fun target(): Snapshot ? =>
    let tree = _Object(2, "")?
    let tip = _Fixture.commit(tree, [], "release")?
    ReadPack(_WritePack(recover val [tree; tip] end)?, _Hex(tip.id)) as Snapshot

  fun apply(): AtomicTags ? =>
    let who = Signature("CI", "a@b", 1)?
    let trigger = "refs/tags/v10"
    let remote =
      Discover.upload(_Fixture.ad(target()?.tip.hex, trigger)) as Remote
    target()?.annotate_and_delete_tag(
      "refs/tags/v1", who, "one", remote.tag_ref(trigger) as TagRef)
      as AtomicTags

  fun caps(): String => "report-status atomic delete-refs"

  fun ad(old: TagRef, caps': String, extra: String = ""): String =>
    _Packet(old.id.hex + " " + old.name + "\x00" + caps' + "\n") +
      extra + "0000"

class \nodoc\ iso _TestAtomicPrepare is UnitTest
  fun name(): String => "git/atomic-prepare"

  fun apply(h: TestHelper) ? =>
    let target = _TagPair.target()?
    let who = Signature("CI", "a@b", 1)?
    let pair = _TagPair()?
    let name' = "refs/tags/v1"
    let trigger = "refs/tags/v10"
    let single = target.annotate(name', who, "one") as Update
    let id = (single.new_id as ObjectId).hex
    h.assert_eq[String](name', pair.created_name)
    h.assert_eq[String](id, pair.created_id.hex)
    h.assert_eq[String](trigger, pair.deleted.name)
    h.assert_eq[String](target.commit.hex, pair.deleted.id.hex)
    for bad in [trigger; "v1"; "refs/heads/v1"].values() do
      h.assert_true(
        target.annotate_and_delete_tag(bad, who, "one", pair.deleted) is
          InvalidRequest)
    end
    for message in [""; "a\x00b"].values() do
      h.assert_true(
        target.annotate_and_delete_tag(name', who, message, pair.deleted) is
          InvalidRequest)
    end

class \nodoc\ iso _TestAtomicPush is UnitTest
  fun name(): String => "git/atomic-push"

  fun apply(h: TestHelper) ? =>
    let pair = _TagPair()?
    let old = pair.deleted
    let caps = _TagPair.caps()
    let ad = _TagPair.ad(old, caps)
    for missing in
      [ ""; "atomic"; "delete-refs"; "report-status"; "atomic delete-refs"
        "report-status atomic"; "report-status delete-refs"
        "report-status-v2 atomic delete-refs"
        "report-status atomicx delete-refs"].values()
    do
      h.assert_true(pair.push(_TagPair.ad(old, missing)) is Unsupported)
    end
    h.assert_true(pair.push("0003") is InvalidData)
    let other = _Packet(old.id.hex + " refs/tags/other\x00" + caps + "\n")
    h.assert_true(pair.push(other + "0000") is StaleRef)
    let moved = _Packet(pair.created_id.hex + " " + old.name + "\x00" + caps)
    let peeled = _Packet(old.id.hex + " " + old.name + "^{}")
    h.assert_true(pair.push(moved + peeled + "0000") is StaleRef)
    let exists = _Packet(pair.created_id.hex + " " + pair.created_name)
    h.assert_true(pair.push(_TagPair.ad(old, caps, exists)) is StaleRef)
    let who = Signature("CI", "a@b", 1)?
    let single =
      _TagPair.target()?.annotate(pair.created_name, who, "one") as Update
    let cmd: String =
      _Names.zero() + " " + pair.created_id.hex + " " + pair.created_name
    let del: String = old.id.hex + " " + _Names.zero() + " " + old.name
    let regular = (single.push(ad) as Push).body
    let prefix: String = _Packet(cmd + "\x00report-status\n") + "0000"
    h.assert_true(regular.at(prefix + "PACK"))
    let minimal = single.push(_TagPair.ad(old, "report-status")) as Push
    h.assert_eq[String](regular, minimal.body)
    h.assert_eq[String](
      _Packet(cmd + "\x00report-status atomic\n") + _Packet(del + "\n") +
        "0000" + regular.trim(prefix.size()),
      (pair.push(ad) as Push).body)

class \nodoc\ iso _TestAtomicStatus is UnitTest
  fun name(): String => "git/atomic-status"

  fun apply(h: TestHelper) ? =>
    let pair = _TagPair()?
    let ad = _TagPair.ad(pair.deleted, _TagPair.caps())
    let push = pair.push(ad) as Push
    let who = Signature("CI", "a@b", 1)?
    let one =
      _TagPair.target()?.annotate(pair.created_name, who, "one") as Update
    let single = one.push(ad) as Push
    let unpack = _Packet("unpack ok\n")
    let fail = _Packet("unpack error\n")
    let a = _Packet("ok " + pair.created_name + "\n")
    let b = _Packet("ok " + pair.deleted.name + "\n")
    let x = _Packet("ng " + pair.created_name + " rejected\n")
    let y = _Packet("ng " + pair.deleted.name + " conflict\n")
    for body in [as String: a + b; b + a; x + y; y + x].values() do
      let reply: String = unpack + body + "0000"
      if (body == (a + b)) or (body == (b + a)) then
        h.assert_true(push.finish(reply) is None)
        h.assert_true(push.finish(reply + "0000") is None)
        h.assert_true(push.finish(fail + body + "0000") is UnknownOutcome)
      else
        h.assert_true(push.finish(reply) is Rejected)
        h.assert_true(push.finish(reply + "0000") is Rejected)
        h.assert_true(push.finish(fail + body + "0000") is Rejected)
      end
      h.assert_true(single.finish(reply) is UnknownOutcome)
      var i: USize = 0
      while i < reply.size() do
        h.assert_true(push.finish(reply.trim(0, i)) is UnknownOutcome)
        i = i + 1
      end
      for suffix in ["000"; "0001"; "00000000"; "0000x"; "x"].values() do
        h.assert_true(push.finish(reply + suffix) is UnknownOutcome)
      end
    end
    for invalid in
      [ a; x; a + a; b + b; x + x; y + y; a + y; y + a; b + x; x + b
        a + b + a; x + y + x; a + _Packet("ok refs/tags/z")
        x + _Packet("ng refs/tags/v100 conflict")
        x + _Packet("ng refs/tags/v10 ")
        _Packet("ng refs/tags/v1") + y].values()
    do
      for end' in ["0000"; "00000000"].values() do
        h.assert_true(push.finish(unpack + invalid + end') is UnknownOutcome)
      end
    end
    h.assert_true(
      push.finish(_Packet("unpack ") + x + y + "0000") is UnknownOutcome)
    let wrong = _Packet("unknown error")
    h.assert_true(push.finish(wrong + x + y + "0000") is UnknownOutcome)
    for sep in ["\r"; "\n"; "\x00"].values() do
      let bad = _Packet("ng refs/tags/v1 bad" + sep + "line")
      let bad_unpack = _Packet("unpack bad" + sep + "line")
      h.assert_true(push.finish(unpack + bad + y + "0000") is UnknownOutcome)
      h.assert_true(push.finish(unpack + y + bad + "0000") is UnknownOutcome)
      h.assert_true(push.finish(bad_unpack + x + y + "0000") is UnknownOutcome)
    end
