use "collections"
use "pony_test"

primitive \nodoc\ _PrivateFixture
  fun remote(ad: String): Remote ? => Discover.upload(ad + "0000") as Remote

  fun bytes(bundle: Bundle): String ? =>
    (bundle.chunks(0)? as String) + (bundle.chunks(1)? as String)

  fun saved(header: String, pack: String): Bundle ? =>
    ReadBundle.retain("# v2 git bundle\n" + header + "\n" + pack) as Bundle

class \nodoc\ iso _TestPrivateResponse is UnitTest
  fun name(): String => "git/private-response"

  fun apply(h: TestHelper) ? =>
    let tree = _Object(2, "")?
    let a = _Fixture.commit(tree, [], "a")?
    let b = _Fixture.commit(tree, [a], "b")?
    let c = _Fixture.commit(tree, [b], "c")?
    let x = _Hex(a.id)
    let y = _Hex(b.id)
    let z = _Hex(c.id)
    let base = _WritePack(recover val [tree; a; b] end)?
    let retained = _PrivateFixture.saved(y + " HEAD\n", base)?
    let response: String = "0008NAK\n" + base
    let old = _PrivateFixture.remote(_Packet(y + " HEAD"))?
    let original =
      (old.fetch_all() as FetchAll).finish_bundle(response) as Bundle
    let ad = _PrivateFixture.remote(_Packet(x + " HEAD"))?
    let ack = _Packet("ACK " + y + "\n")
    let empty = _WritePack(recover val Array[_Object] end)?
    let duplicate = _WritePack(recover val [a] end)?
    let nak = _Packet("NAK\n")
    let no_head = _PrivateFixture.remote(_Packet(z + " refs/heads/new"))?
    let only = no_head.refresh_private_bundle(original) as FetchBundleChanges
    h.assert_eq[String](
      _Packet("want " + z + "\n") + "0000" + _Packet("done\n"),
      only.body)
    let changed = _WritePack(recover val [c] end)?
    h.assert_true(only.finish(ack + changed) is InvalidData)
    let twice = _WritePack(recover val [c; c] end)?
    h.assert_true(only.finish(nak + twice) is InvalidData)
    for saved in [original; retained].values() do
      let rollback = ad.refresh_private_bundle(saved) as FetchBundleChanges
      h.assert_eq[String](
        _Packet("want " + x + "\n") + "0000" + _Packet("have " + y + "\n") +
          _Packet("done\n"),
        rollback.body)
      for prefix in [ack; _Packet("ACK " + y)].values() do
        let result = rollback.finish(prefix + empty) as Bundle
        h.assert_true(result._stored() is saved._stored())
        h.assert_true(ad.refresh_private_bundle(result) is RefsUnchanged)
        h.assert_eq[String](y, (result.repository.at_id(y) as Snapshot).tip.hex)
      end
      for prefix in [nak; _Packet("NAK")].values() do
        h.assert_true(rollback.finish(prefix + empty) is MissingObject)
        let result = rollback.finish(prefix + duplicate) as Bundle
        h.assert_true(result._stored() is saved._stored())
      end
      for bad in
        [ as String: _Packet("ACK " + x); _Packet("ACK " + z)
          _Packet("ACK " + y + " continue"); _Packet("ACK " + y.upper())
          _Packet("NAK " + y); ack + ack; nak + ack; "0000"; "0005a"
          _Packet("ERR withheld")
        ].values()
      do
        h.assert_true(rollback.finish(bad + duplicate) is InvalidData)
      end
      h.assert_true(rollback.finish(_Packet("ERR withheld")) is FetchRejected)
      h.assert_true(rollback.finish(_Packet("ERR ")) is InvalidData)
      h.assert_true(rollback.finish(nak + duplicate + "x") is InvalidData)
      let all = ad.fetch_all() as FetchAll
      h.assert_true(all.finish(ack + base) is InvalidData)
      let advance = _PrivateFixture.remote(_Packet(z + " HEAD"))?
      let fetch = advance.refresh_private_bundle(saved) as FetchBundleChanges
      h.assert_true(fetch.finish(ack + empty) is MissingObject)
      h.assert_true(fetch.finish(nak + duplicate) is MissingObject)
      let thin: String =
        "PACK\x00\x00\x00\x02\x00\x00\x00\x01" + "v" + tree.id +
          _Zlib.store("\x00\x03\x03abc")
      h.assert_true(fetch.finish(ack + thin + _Sha1(thin)?) is InvalidData)
      let reply = _WritePack(recover val [c] end)?
      let result = fetch.finish(ack + reply) as Bundle
      let reopened = ReadBundle.retain(_PrivateFixture.bytes(result)?) as Bundle
      for joined in [result; reopened].values() do
        let v = joined.repository.snapshot("HEAD") as Snapshot
        h.assert_eq[String](z, v.commit.hex)
        h.assert_true(v.includes(ObjectId._create(a.id)) is true)
        let back = ad.refresh_private_bundle(joined) as FetchBundleChanges
        let prev = back.finish(_Packet("ACK " + z) + empty) as Bundle
        h.assert_true(prev._stored() is joined._stored())
      end
      h.assert_true(saved.repository.at_id(z) is MissingObject)
    end

class \nodoc\ iso _TestPrivateRequest is UnitTest
  fun name(): String => "git/private-negotiation"

  fun apply(h: TestHelper) ? =>
    for count in [as USize: 0; 1; 255; 256; 257].values() do
      _check(h, count)?
    end

  fun _check(h: TestHelper, count: USize) ? =>
    let tree = _Object(2, "")?
    let extra = _Fixture.commit(tree, [], "extra")?
    let gone = _Fixture.commit(tree, [], "gone")?
    let hidden = _Fixture.commit(tree, [], "hidden")?
    let next = _Fixture.commit(tree, [], "next")?
    let new_id = _Hex(next.id)
    let also = _Hex(extra.id)
    let header = recover iso String end
    let incoming = recover iso String end
    let objects = recover iso Array[_Object] end
    objects .> push(tree) .> push(extra) .> push(gone) .> push(hidden)
    let caps = " ofs-delta no-progress"
    let same: String =
      _Hex(hidden.id) + " refs/tags/v1\n" + _Hex(tree.id) + " refs/heads/t\n"
    header.append(same)
    header.append(_Hex(gone.id) + " refs/heads/deleted\n")
    header.append(also + " refs/pull/9/head\n")
    incoming.append(_Packet(new_id + " HEAD\x00" + caps.trim(1) + "\n"))
    incoming.append(_Packet(new_id + " refs/heads/new\n"))
    incoming.append(_Packet(also + " refs/tags/extra\n"))
    incoming.append(_Packet(_Hex(hidden.id) + " refs/tags/v1\n"))
    incoming.append(_Packet(_Hex(tree.id) + " refs/heads/t\n"))
    let eligible = Array[String]
    for i in Range[USize].till(0, count) do
      let commit = _Fixture.commit(tree, [], i.string())?
      objects.push(commit)
      let id = _Hex(commit.id)
      eligible.push(id)
      if i == 0 then header.append(id + " HEAD\n") end
      let suffix: String = " refs/heads/n" + i.string() + "\n"
      header.append(id + suffix)
      let current = if i == 1 then new_id else id end
      incoming.append(_Packet(current + suffix))
      header.append(id + " refs/heads/alias" + i.string() + "\n")
      incoming.append(_Packet(id + " refs/heads/alias" + i.string() + "\n"))
    end
    let saved =
      _PrivateFixture.saved(consume header, _WritePack(consume objects)?)?
    let ad = _PrivateFixture.remote(consume incoming)?
    let request = ad.refresh_private_bundle(saved) as FetchBundleChanges
    let lines: _Packets = _Packets(request.body)
    let first = lines.read()? as String
    let second = lines.read()? as String
    h.assert_true(
      ((first == ("want " + new_id + caps)) and (second == ("want " + also))) or
        ((first == ("want " + also + caps)) and (second == ("want " + new_id))))
    h.assert_true(lines.read()? is None)
    let wanted = Set[String] .> union(eligible.values())
    let sent = Set[String]
    for i in Range[USize].till(0, count.min(256)) do
      let line = lines.read()? as String
      h.assert_true(line.at("have "))
      let id = line.trim(5)
      h.assert_true(wanted.contains(id))
      h.assert_false(sent.contains(id))
      if i < 2 then h.assert_eq[String](eligible(i)?, id) end
      sent.set(id)
    end
    h.assert_eq[String]("done", lines.read()? as String)
    h.assert_true(lines.done())
    let pack = _WritePack(recover val [extra; next] end)?
    for id in eligible.values() do
      if not sent.contains(id) then
        h.assert_true(
          request.finish(_Packet("ACK " + id) + pack) is InvalidData)
      end
    end
    h.assert_true(
      request.finish(_Packet("ACK " + _Hex(hidden.id)) + pack) is InvalidData)
    let nak = _Packet("NAK")
    let one = _WritePack(recover val [next] end)?
    h.assert_true(request.finish(nak + one) is MissingObject)
    let other = _WritePack(recover val [extra] end)?
    if count >= 2 then
      let ack = _Packet("ACK " + eligible(1)?)
      h.assert_true(request.finish(ack + other) is MissingObject)
      let both = request.finish(ack + pack) as Bundle
      h.assert_true(ad.refresh_private_bundle(both) is RefsUnchanged)
    end
    let result = request.finish(nak + pack) as Bundle
    h.assert_true(ad.refresh_private_bundle(result) is RefsUnchanged)
    h.assert_false(result.repository.refs.contains("refs/heads/deleted"))
    h.assert_eq[String](
      _Hex(gone.id),
      (result.repository.at_id(_Hex(gone.id)) as Snapshot).commit.hex)

class \nodoc\ iso _TestPrivatePack is UnitTest
  fun name(): String => "pack/private-union"

  fun apply(h: TestHelper) ? =>
    let base = _Object(3, "abc")?
    let result = _Object(3, "abcd")?
    let extra = _Object(3, "more")?
    let delta = _Zlib.store(_Hex.decode("030490030164")?)
    let full: String = "3" + _Zlib.store("abc")
    let ofs: String = "f" + String.from_array([full.size().u8()]) + delta
    let fwd: String = "v" + base.id + delta
    let a = _StoredPack.read(_WritePack(recover val [base] end)?)?
    let b = _StoredPack.read(_WritePack(recover val [result] end)?)?
    let c = _StoredPack.read(_WritePack(recover val [extra] end)?)?
    let ab = _StoredPack.read(_WritePack(recover val [base; result] end)?)?
    let big = _Object(3, _Encoded.records(16384))?
    let mixed = _StoredPack.read(_WritePack(recover val [base; big] end)?)?
    let joined = _StoredPack.read(a.merge(mixed)?.data)?
    h.assert_eq[USize](3, joined.blocks)
    _bounds(h, a, mixed, joined)?
    let offset = _pair(full + ofs)?
    let forward = _pair(fwd + full)?
    // Three base bytes, six delta instruction bytes and four result bytes.
    h.assert_eq[USize](13, offset.decoded)
    h.assert_eq[USize](13, forward.decoded)
    h.assert_true(result.matches(offset.objects(result.id)?))
    for other in [_Object(2, "abc")?; result].values() do
      h.assert_false(base.matches(other))
      let store = recover iso Map[String, _Object] end
      store(base.id) = other
      let bad = _StoredPack._create(a.data, consume store, 3, 1)
      try
        a.merge(bad)?
        h.fail("Accepted conflicting objects for the same ID")
      end
    end
    let three = _WritePack(recover val [base; big; result] end)?
    let partial = _StoredPack.read(three)?
    let combined = _StoredPack.read(a.merge(partial)?.data)?
    h.assert_eq[USize](4, combined.blocks)
    _bounds(h, a, partial, combined)?
    let all = [a; b; c; ab; offset; forward]
    for left in all.values() do
      for right in all.values() do
        let merged = left.merge(right)?
        let unique = Set[String]
        unique .> union(left.objects.keys()) .> union(right.objects.keys())
        let reopened = _StoredPack.read(merged.data)?
        h.assert_eq[USize](unique.size(), reopened.objects.size())
        h.assert_eq[USize](unique.size(), merged.objects.size())
        for input in [left; right].values() do
          for (id, obj) in input.objects.pairs() do
            for pack in [reopened; merged].values() do
              h.assert_eq[U8](obj.kind, pack.objects(id)?.kind)
              h.assert_eq[String](obj.body, pack.objects(id)?.body)
            end
          end
        end
        let old = left.data.trim(12, left.data.size() - 20)
        h.assert_true(merged.data.at(old, 12))
        if unique.size() == left.objects.size() then
          h.assert_true(merged is left)
        elseif unique.size() == (left.objects.size() + right.objects.size())
        then
          let records = right.data.trim(12, right.data.size() - 20)
          h.assert_true(merged.data.at(records, (12 + old.size()).isize()))
        end
        _bounds(h, left, right, reopened)?
        _bounds(h, merged, c, _StoredPack.read(merged.merge(c)?.data)?)?
      end
    end

  fun _pair(entries: String): _StoredPack ? =>
    let data: String = "PACK\x00\x00\x00\x02\x00\x00\x00\x02" + entries
    _StoredPack.read(data + _Sha1(data)?)?

  fun _bounds(
    h: TestHelper,
    left: _StoredPack,
    right: _StoredPack,
    expected: _StoredPack)
    ?
  =>
    let bytes = expected.decoded
    let size = expected.data.size()
    let n = expected.objects.size()
    let blocks = expected.blocks
    let out = left.merge(right, _Budget(bytes, size, n, blocks))?
    h.assert_eq[String](expected.data, out.data)
    h.assert_eq[USize](bytes, out.decoded)
    h.assert_eq[USize](blocks, out.blocks)
    for budget in
      [ as _Budget: _Budget(bytes - 1, size, n, blocks)
        _Budget(bytes, size - 1, n, blocks)
        _Budget(bytes, size, n - 1, blocks)
        _Budget(bytes, size, n, blocks - 1) ].values()
    do
      try
        left.merge(right, budget)?
        h.fail("Accepted an oversized combined pack")
      end
    end
