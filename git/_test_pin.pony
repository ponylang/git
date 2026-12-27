use "collections"
use "pony_test"

class \nodoc\ iso _TestPinRequest is UnitTest
  fun name(): String => "git/pin-request"

  fun apply(h: TestHelper) ? =>
    let one: String = "1" + _Names.zero().trim(1)
    let other: String = "2" + _Names.zero().trim(1)
    let reachable = "allow-reachable-sha1-in-want"
    let tip = "allow-tip-sha1-in-want"
    let prefix: String = other + " refs/tags/v1\x00"
    let upload: String = _Packet(prefix + reachable + " shallow\n") + "0000"
    let any = Discover.upload(upload) as Remote
    let plain = Discover.upload(_Fixture.ad(other)) as Remote
    for server in [any; plain].values() do
      for id in
        [ as String: ""; _Names.zero(); one.trim(2); one.trim(1)
          one + "0"; one + "00"; one + one.trim(16)
        ].values()
      do
        h.assert_true(server.fetch_commit(id) is InvalidRequest)
      end
      for i in Range[USize].till(0, 40) do
        let start = one.trim(0, i)
        let rest = one.trim(i + 1)
        for bad in ["A"; "g"; "\x00"; "\n"].values() do
          let invalid: String = start + bad + rest
          h.assert_true(server.fetch_commit(invalid) is InvalidRequest)
        end
        let valid: String = start + "a" + rest
        _check(h, server.fetch_commit(valid), valid, 1, server is any)?
      end
    end

    let peeled: String = _Packet(one + " refs/tags/v1^{}\n")
    let boundary: String = _Packet("shallow " + one + "\n")
    let both: String = tip + " " + reachable
    let options: Array[String] = [""; tip; reachable; both; reachable + "x"]
    for cap in options.values() do
      for shallow in [false; true].values() do
        let extra = if shallow then " shallow" else "" end
        let ad: String = _Packet(prefix + cap + extra + "\n")
        for tail in [""; boundary; peeled].values() do
          let server = Discover.upload(ad + tail + "0000") as Remote
          let allowed = (tail == peeled) or (cap == both) or (cap == reachable)
          for depth in [as U16: 0; 1; 2; 65535].values() do
            let can_fetch = shallow or (depth == 0)
            let direct = server.fetch_commit(other, depth)
            _check(h, direct, other, depth, can_fetch)?
            let request =
              if depth == 1 then server.fetch_commit(one)
              else server.fetch_commit(one, depth)
              end
            _check(h, request, one, depth, can_fetch and allowed)?
          end
        end
      end
    end

    let ad: String = _Packet(prefix + "shallow\n")
    let refname = "refs/tags/v1"
    let server = Discover.upload(ad + peeled + "0000") as Remote
    h.assert_eq[USize](1, server.refs.size())
    h.assert_eq[String](other, server.refs(refname)?.hex)
    h.assert_eq[String](_want(other, 0), (server.fetch(refname) as Fetch).body)
    h.assert_eq[String](_want(other, 0), (server.fetch_all() as FetchAll).body)
    let deletion = server.delete_tag(refname) as Update
    h.assert_eq[String](other, (deletion.old_id as ObjectId).hex)
    h.assert_true(deletion.push(_Fixture.ad(one, refname)) is StaleRef)
    let wrong = _Packet(one + " refs/tags/v2^{}\n")
    for bad in [as String: peeled; ad + wrong; ad + peeled + peeled].values() do
      h.assert_true(Discover.upload(bad + "0000") is InvalidData)
    end

  fun _want(id: String, depth: U16): String =>
    if depth == 0 then
      _Packet("want " + id + "\n") + "00000009done\n"
    else
      _Packet("want " + id + " shallow\n") +
        _Packet("deepen " + depth.string() + "\n") + "00000009done\n"
    end

  fun _check(
    h: TestHelper,
    request: (Fetch | GitError),
    id: String,
    depth: U16,
    allowed: Bool)
    ?
  =>
    if allowed then
      h.assert_eq[String](_want(id, depth), (request as Fetch).body)
    else
      h.assert_true(request is Unsupported)
    end

class \nodoc\ iso _TestPinFinish is UnitTest
  fun name(): String => "git/pin-finish"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "locked")?
    let root = _Object(2, "100644 path\x00" + file.id)?
    let older = _Fixture.commit(root, [], "first")?
    let empty = _Object(2, "")?
    let newer = _Fixture.commit(empty, [older], "next")?
    let hex = _Hex(older.id)
    let tagobj = _Object(4, "object " + hex + "\ntype commit\ntag v1\n\nv1")?
    let refname = "refs/tags/v1"
    let branch = "refs/heads/main"
    let first = _Packet(hex + " " + branch + "\x00allow-reachable-sha1-in-want")
    let ad: String = first + _Packet(_Hex(tagobj.id) + " " + refname) + "0000"
    let remote = Discover.upload(ad) as Remote
    let content: Array[_Object] val = [file; root; older; empty; newer; tagobj]
    let pack = _WritePack(content)?
    let response: String = "0008NAK\n" + pack
    let request = remote.fetch_commit(hex, 0) as Fetch
    let pin = request.finish(response) as Snapshot
    h.assert_eq[String]("", pin.name)
    h.assert_eq[String](hex, pin.tip.hex)
    h.assert_eq[String](hex, pin.commit.hex)
    h.assert_eq[String]("locked", pin.file("path") as String)
    let named = (remote.fetch(branch) as Fetch).finish(response) as Snapshot
    let user = Signature("CI", "ci@example.org", 1)?
    let put = Put("path", "modified")
    h.assert_true(pin.edit([put], user, "x") is InvalidRequest)
    h.assert_true(pin.replace_all_files([put], user, "x") is InvalidRequest)
    h.assert_true(pin.replay(pin, [put], user, "x") is InvalidRequest)
    h.assert_true(pin.replay(named, [put], user, "x") is InvalidRequest)
    h.assert_true(named.replay(pin, [put], user, "x") is InvalidRequest)
    let proposal = pin.tag_commit(refname) as Update
    h.assert_eq[String](hex, (proposal.new_id as ObjectId).hex)
    h.assert_true(proposal.push(_Fixture.ad(hex, refname)) is StaleRef)
    let note = pin.annotate("refs/tags/note", user, "v1") as Update
    h.assert_eq[String]("refs/tags/note", note.name)

    let repo = (remote.fetch_all() as FetchAll).finish(response) as Repository
    let by_name = (remote.fetch(refname) as Fetch).finish(response)
    let id = _Hex(tagobj.id)
    for read in [by_name; repo.at_id(id); ReadPack(pack, id)].values() do
      let snapshot = read as Snapshot
      h.assert_eq[String](id, snapshot.tip.hex)
      h.assert_eq[String](hex, snapshot.commit.hex)
    end
    for obj in [file; root; tagobj].values() do
      let wrong = remote.fetch_commit(_Hex(obj.id), 0) as Fetch
      h.assert_true(wrong.finish(response) is Unsupported)
      let alone: String = "0007NAK" + _WritePack(recover val [obj] end)?
      h.assert_true(wrong.finish(alone) is Unsupported)
    end
    let no_tree = _WritePack(recover val [older] end)?
    h.assert_true(request.finish("0007NAK" + no_tree) is MissingObject)
    let other = _WritePack(recover val [newer; empty] end)?
    let alternative: String = "0007NAK" + other
    let next = remote.fetch_commit(_Hex(newer.id), 0) as Fetch
    let view = next.finish(alternative) as Snapshot
    h.assert_eq[String](_Hex(newer.id), view.commit.hex)
    h.assert_true(request.finish(alternative) is MissingObject)
    let malformed = _Object(1, "tree invalid\n")?
    let bad_tree = _Fixture.commit(file, [], "bad")?
    for obj in [malformed; bad_tree].values() do
      let broken = remote.fetch_commit(_Hex(obj.id), 0) as Fetch
      let data = _WritePack(recover val [obj; file] end)?
      h.assert_true(broken.finish("0007NAK" + data) is InvalidData)
    end
    h.assert_true(request.finish(response + "x") is InvalidData)

class \nodoc\ iso _TestUploadRejection is UnitTest
  fun name(): String => "git/upload-rejection"

  fun apply(h: TestHelper) ? =>
    let id: String = "1" + _Names.zero().trim(1)
    let ad = _Packet(id + " HEAD\x00shallow\n")
    let remote = Discover.upload(ad + "0000") as Remote
    let pin = remote.fetch_commit(id) as Fetch
    let batch = remote.fetch_commits([id]) as FetchCommits
    let named = remote.fetch("HEAD") as Fetch
    let all = remote.fetch_all() as FetchAll
    let boundary = _Packet("shallow " + id + "\n")
    let partial' = Discover.upload(ad + boundary + "0000") as Remote
    let limited = partial'.fetch_all() as FetchAll
    for detail in ["ERR withheld"; "ERR withheld\n"].values() do
      let packet: String = _Packet(detail)
      h.assert_true(pin.finish(packet) is FetchRejected)
      h.assert_true(batch.finish(packet) is FetchRejected)
      h.assert_true(named.finish(packet) is FetchRejected)
      h.assert_true(all.finish(packet) is FetchRejected)
      h.assert_true(all.finish_bundle(packet) is FetchRejected)
      h.assert_true(limited.finish_bundle(packet) is Unsupported)
      h.assert_false(FetchRejected.string().contains("withheld"))
      for bad in
        [ as String: _Packet("ERR "); _Packet("ERR \n"); _Packet("ERR")
          packet.trim(0, packet.size() - 1); packet + "0000"
          packet + "0007NAK"; "0000" + packet; boundary + "0000" + packet
        ].values()
      do
        h.assert_true(pin.finish(bad) is InvalidData)
        h.assert_true(batch.finish(bad) is InvalidData)
        h.assert_true(named.finish(bad) is InvalidData)
        h.assert_true(all.finish(bad) is InvalidData)
        h.assert_true(all.finish_bundle(bad) is InvalidData)
      end
    end

class \nodoc\ iso _TestShallowLimit is UnitTest
  fun name(): String => "git/shallow-record-limit"

  fun apply(h: TestHelper) ? =>
    let root = _Object(2, "")?
    let tip = _Fixture.commit(root, [], "first")?
    let hex = _Hex(tip.id)
    let ad = _Packet(hex + " HEAD\x00shallow")
    let remote = Discover.upload(ad + "0000") as Remote
    let request = remote.fetch_commit(hex) as Fetch
    let boundary = _Packet("shallow " + hex + "\n")
    let pack = _WritePack(recover val [tip; root] end)?
    let body = recover iso String(boundary.size() * 100_000) end
    for i in Range[USize].till(0, 100_000) do body.append(boundary) end
    body.append("00000008NAK\n")
    body.append(pack)
    let response: String = consume body
    let view = request.finish(response) as Snapshot
    h.assert_eq[String](hex, view.commit.hex)
    h.assert_true(request.finish(boundary + response) is InvalidData)

class \nodoc\ iso _TestPackedSnapshot is UnitTest
  fun name(): String => "git/packed-snapshot"

  fun apply(h: TestHelper) ? =>
    let file = _Object(3, "locked")?
    let root = _Object(2, "100644 path\x00" + file.id)?
    let older = _Fixture.commit(root, [], "parent")?
    let tip = _Fixture.commit(root, [older], "current")?
    let hex = _Hex(tip.id)
    let tagobj = _Object(4, "object " + hex + "\ntype commit\ntag v1\n\nv1")?
    let tag_id = _Hex(tagobj.id)
    let refname = "refs/tags/v1"
    let branch = "refs/heads/main"
    let ad = _Packet(hex + " " + branch + "\x00shallow\n")
    let remote =
      Discover.upload(ad + _Packet(tag_id + " " + refname) + "0000") as Remote
    let pack = _WritePack(recover val [file; root; tip; tagobj] end)?
    let full: String = "0008NAK\n" + pack
    let shallow: String = _Packet("shallow " + hex + "\n") + "0000" + full
    let key = remote.refs.keys().next()?
    let selected = (remote.fetch(key) as Fetch).finish(full) as Snapshot
    h.assert_eq[String](key, selected.name)
    h.assert_true(key.cpointer() isnt selected.name.cpointer())
    let user = Signature("CI", "ci@example.org", 1)?
    let edit = Put("path", "new")
    for depth in [as U16: 0; 1].values() do
      let response = if depth == 1 then shallow else full end
      let named = remote.fetch(branch, depth) as Fetch
      let tagged = remote.fetch(refname, depth) as Fetch
      let pin = remote.fetch_commit(hex, depth) as Fetch
      let wrong = remote.fetch_commit(tag_id, depth) as Fetch
      h.assert_true(wrong.finish_pack(response) is Unsupported)
      for request in [named; tagged; pin].values() do
        let result = request.finish_pack(response) as PackedSnapshot
        h.assert_eq[String](pack, result.pack)
        let view = result.snapshot
        let expected =
          if request is named then branch
          elseif request is tagged then refname
          else ""
          end
        let tip_id = if request is tagged then tag_id else hex end
        h.assert_eq[String](expected, view.name)
        h.assert_eq[String](tip_id, view.tip.hex)
        h.assert_eq[String](hex, view.commit.hex)
        h.assert_eq[String]("locked", view.file("path") as String)
        let saved = ReadPack(result.pack, view.commit.hex) as Snapshot
        h.assert_eq[String]("", saved.name)
        h.assert_eq[String](hex, saved.commit.hex)
        h.assert_eq[String]("locked", saved.file("path") as String)
        h.assert_true(saved.additions() is MissingObject)
        h.assert_true(saved.edit([edit], user, "x") is InvalidRequest)
        let dest = "refs/heads/topic"
        let expected_id = selected.edit_new_branch(dest, [edit], user, "x")
          as Update
        for source in [view; saved].values() do
          let direct = source.create_branch(dest) as Update
          h.assert_eq[String](dest, direct.name)
          h.assert_true(direct.old_id is None)
          h.assert_eq[String](hex, (direct.new_id as ObjectId).hex)
          let child = source.edit_new_branch(dest, [edit], user, "x") as Update
          h.assert_eq[String](dest, child.name)
          h.assert_true(child.old_id is None)
          h.assert_true(
            (expected_id.new_id as ObjectId) == (child.new_id as ObjectId))
        end
        h.assert_true(request.finish_pack(response + "x") is InvalidData)
        h.assert_true(request.finish_pack(_Packet("ERR no")) is FetchRejected)
      end
      let now = (named.finish_pack(response) as PackedSnapshot).snapshot
      let updated = now.edit([edit], user, "x") as Update
      h.assert_eq[String](branch, updated.name)
      let prefix: String = response.trim(0, response.size() - pack.size())
      let missing: String = prefix + _WritePack(recover val [tip] end)?
      h.assert_true(pin.finish_pack(missing) is MissingObject)
    end
